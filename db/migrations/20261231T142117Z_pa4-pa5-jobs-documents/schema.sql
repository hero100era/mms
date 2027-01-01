-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

GRANT EXECUTE ON FUNCTION assert_job_assignee_eligible(p_job_type text, p_user_id uuid, p_role_slot text, p_lead_grade integer) TO PUBLIC;

DROP FUNCTION IF EXISTS assert_job_assignee_eligible(text, uuid, text, integer);

CREATE OR REPLACE FUNCTION pa_assert_project_submission_writable(
    p_project_id uuid,
    p_primary_job_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.active_role();
  v_uid uuid := private.uid();
  v_proj record;
begin
  select p.id, p.status, p.office_unit_id, p.handling_unit_id
    into v_proj
    from pa.project p
   where p.id = p_project_id;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.status <> 'open' then
    raise exception 'project_not_open' using errcode = '22023';
  end if;

  if v_role = 'ext_user' then
    if not exists (
      select 1
        from pa.project_party pp
       where pp.project_id = p_project_id
         and pp.party_role in ('applicant', 'designer')
         and pp.org_id = any(private.my_writable_org_ids())
    ) then
      raise exception 'unauthorized' using errcode = '42501';
    end if;
    return;
  end if;

  if v_role = 'int_sysadmin' then
    raise exception 'sysadmin_cannot_manage_pa_project' using errcode = '42501';
  end if;

  -- Lead of primary PAC job may also manage documents/submissions
  if p_primary_job_id is not null and exists (
    select 1 from survey.job j
     where j.id = p_primary_job_id
       and j.lead_user_id = v_uid
  ) then
    return;
  end if;

  if v_role in ('int_surveyor', 'int_manager') and exists (
    select 1
      from pa.project_job pj
      join survey.job j on j.id = pj.job_id
     where pj.project_id = p_project_id
       and j.lead_user_id = v_uid
  ) then
    return;
  end if;

  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');
end;
$$;

CREATE OR REPLACE FUNCTION pa_assert_document_writable(
    p_document_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_doc record;
begin
  select d.id, d.project_id, d.primary_job_id, d.status
    into v_doc
    from pa.document d
   where d.id = p_document_id;
  if not found then
    raise exception 'pa_document_not_found' using errcode = 'P0002';
  end if;
  if v_doc.status <> 'active' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  perform private.pa_assert_project_submission_writable(v_doc.project_id, v_doc.primary_job_id);
end;
$$;

CREATE OR REPLACE FUNCTION pa_assert_qualified_for_revision(
    p_user_id uuid,
    p_revision_id uuid,
    p_at timestamptz DEFAULT now()
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_doc record;
  v_v record;
  v_col text;
  v_count int := 0;
begin
  select d.discipline_row_code, d.project_id
    into v_doc
    from pa.document_revision r
    join pa.document d on d.id = r.document_id
   where r.id = p_revision_id;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;

  if private.user_has_overdue_monitoring(p_user_id) then
    raise exception 'monitoring_overdue_or_unsatisfactory' using errcode = '42501';
  end if;

  for v_v in
    select s.id as ship_id, s.type_mms
      from pa.revision_vessel rv
      join pa.project_vessel pv on pv.id = rv.project_vessel_id
      join fleet.ship s on s.id = pv.ship_id
     where rv.revision_id = p_revision_id
  loop
    v_count := v_count + 1;
    v_col := private.pa_scope_col(v_v.type_mms);
    if v_col is null then
      raise exception 'ship_scope_unmapped' using errcode = '22023';
    end if;
    if not private.qual_has_matrix_cell(p_user_id, v_doc.discipline_row_code, v_col, array['Q', 'L'], p_at) then
      raise exception 'unqualified_for_discipline_scope' using errcode = '42501';
    end if;
  end loop;

  if v_count = 0 then
    raise exception 'revision_has_no_vessels' using errcode = '22023';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION pa_can_read_pa_document(
    p_pa_document_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_project_id uuid;
begin
  select d.project_id into v_project_id from pa.document d where d.id = p_pa_document_id;
  if not found then
    return false;
  end if;
  return private.pa_can_read_project(v_project_id);
end;
$$;

CREATE OR REPLACE FUNCTION pa_can_read_pa_letter(
    p_pa_letter_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_rec record;
begin
  select l.project_id, l.status into v_rec from pa.letter l where l.id = p_pa_letter_id;
  if not found then
    return false;
  end if;
  if private.active_role() = 'ext_user' and v_rec.status <> 'issued' then
    return false;
  end if;
  return private.pa_can_read_project(v_rec.project_id);
end;
$$;

CREATE OR REPLACE FUNCTION pa_entity_scope_unit(
    p_entity_type text,
    p_entity_id uuid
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
  if p_entity_type = 'pa_document' then
    select p.handling_unit_id into v_unit_id
      from pa.document d
      join pa.project p on p.id = d.project_id
     where d.id = p_entity_id;
  elsif p_entity_type = 'pa_letter' then
    select p.handling_unit_id into v_unit_id
      from pa.letter l
      join pa.project p on p.id = l.project_id
     where l.id = p_entity_id;
  end if;
  return v_unit_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_user_qualified_for_project_discipline(
    p_user_id uuid,
    p_project_id uuid,
    p_discipline_row_code text,
    p_at timestamptz DEFAULT now()
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if p_user_id is null or p_project_id is null or p_discipline_row_code is null then
    return false;
  end if;
  if exists (
    select 1 from pa.project_vessel pv
     where pv.project_id = p_project_id
       and pv.is_active is true
  ) then
    return exists (
      select 1
        from pa.project_vessel pv
        join fleet.ship s on s.id = pv.ship_id
       where pv.project_id = p_project_id
         and pv.is_active is true
         and private.pa_scope_col(s.type_mms) is not null
         and private.qual_has_matrix_cell(
               p_user_id,
               p_discipline_row_code,
               private.pa_scope_col(s.type_mms),
               array['Q', 'L'],
               p_at
             )
    );
  end if;
  -- No active vessels linked yet: require any active Q/L cell in this discipline
  return exists (
    select 1
      from qual.staff_matrix_entry e
      join qual.matrix_row r
        on r.section = 'plan_approval'
       and r.code = e.row_code
     where e.user_id = p_user_id
       and e.row_code = p_discipline_row_code
       and e.status = 'active'
       and e.revoked_at is null
       and e.valid @> coalesce(p_at, now())
       and e.level in ('Q', 'L')
       and r.active is true
  );
end;
$$;

CREATE OR REPLACE FUNCTION assert_job_assignee_eligible(
    p_job_type text,
    p_user_id uuid,
    p_role_slot text,
    p_lead_grade integer DEFAULT NULL,
    p_job_id uuid DEFAULT NULL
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
    if p_job_id is not null then
      if not exists (
        select 1
          from pa.project_job pj
         where pj.job_id = p_job_id
           and private.pa_user_qualified_for_project_discipline(p_user_id, pj.project_id, pj.discipline_row_code)
      ) then
        if p_role_slot = 'lead' then
          raise exception 'unqualified_lead' using errcode = '42501';
        else
          raise exception 'unqualified_reviewer' using errcode = '42501';
        end if;
      end if;
    else
      if not exists (
        select 1
          from qual.staff_matrix_entry sme
          join qual.matrix_row r on r.section = 'plan_approval' and r.code = sme.row_code
         where sme.user_id = p_user_id
           and sme.status = 'active'
           and sme.revoked_at is null
           and sme.valid @> now()
           and sme.level in ('Q', 'L')
           and r.active is true
      ) then
        if p_role_slot = 'lead' then
          raise exception 'unqualified_lead' using errcode = '42501';
        else
          raise exception 'unqualified_reviewer' using errcode = '42501';
        end if;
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

REVOKE EXECUTE ON FUNCTION assert_job_assignee_eligible(p_job_type text, p_user_id uuid, p_role_slot text, p_lead_grade integer, p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_assert_document_writable(p_document_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_assert_project_submission_writable(p_project_id uuid, p_primary_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_assert_qualified_for_revision(p_user_id uuid, p_revision_id uuid, p_at timestamp with time zone) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_can_read_pa_document(p_pa_document_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_can_read_pa_letter(p_pa_letter_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_entity_scope_unit(p_entity_type text, p_entity_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_user_qualified_for_project_discipline(p_user_id uuid, p_project_id uuid, p_discipline_row_code text, p_at timestamp with time zone) FROM PUBLIC;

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
  if v_doc.entity_type like 'pa_%' then
    raise exception 'document_entity_mismatch' using errcode = '22023';
  end if;
end;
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
          when d.entity_type = 'pa_document' then
            private.pa_can_read_pa_document(d.entity_id)
          when d.entity_type = 'pa_letter' then
            private.pa_can_read_pa_letter(d.entity_id)
          else false
        end
      )
  );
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
  elsif v_doc.entity_type in ('pa_document', 'pa_letter') then
    v_unit_id := private.pa_entity_scope_unit(v_doc.entity_type, v_doc.entity_id);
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

CREATE OR REPLACE FUNCTION pa_assert_project_manage_access(
    p_project_id uuid,
    p_action_code text DEFAULT 'pa.project.manage'
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.active_role();
  v_proj record;
begin
  if v_role = 'int_sysadmin' then
    raise exception 'sysadmin_cannot_manage_pa_project' using errcode = '42501';
  end if;
  if v_role not in ('int_coordinator', 'int_manager') then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  perform private.assert_not_break_glass(p_action_code);
  perform private.assert_authority(p_action_code);

  if not private.user_in_department('plan_approval_centre') then
    raise exception 'pac_department_required' using errcode = '42501';
  end if;

  if p_project_id is not null then
    select p.office_unit_id, p.handling_unit_id
      into v_proj
      from pa.project p
     where p.id = p_project_id;
    if not found then
      raise exception 'project_not_found' using errcode = 'P0002';
    end if;
    if not (
      v_proj.handling_unit_id = any(private.my_units())
      or v_proj.office_unit_id = any(private.my_handling_offices())
    ) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION pa_can_read_project(
    p_project_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.active_role();
  v_uid uuid := private.uid();
  v_proj record;
begin
  if p_project_id is null then
    return false;
  end if;
  if private.is_worker() then
    return true;
  end if;
  if v_uid is null then
    return false;
  end if;
  if v_role in ('int_compliance', 'int_sysadmin') then
    return true;
  end if;

  if v_role = 'ext_user' then
    return exists (
      select 1
        from pa.project_party pp
       where pp.project_id = p_project_id
         and pp.org_id = any(private.my_org_ids())
    );
  end if;

  select p.office_unit_id, p.handling_unit_id
    into v_proj
    from pa.project p
   where p.id = p_project_id;
  if not found then
    return false;
  end if;

  if v_proj.handling_unit_id = any(private.my_units())
     or v_proj.office_unit_id = any(private.my_handling_offices()) then
    return true;
  end if;

  if exists (
    select 1
      from pa.project_job pj
      join survey.job j on j.id = pj.job_id
     where pj.project_id = p_project_id
       and (
         j.lead_user_id = v_uid
         or j.reviewer_user_id = v_uid
         or exists (
           select 1
             from survey.job_participant jp
            where jp.job_id = j.id
              and jp.user_id = v_uid
         )
       )
  ) then
    return true;
  end if;

  return false;
end;
$$;

CREATE OR REPLACE FUNCTION qual_has_matrix_cell(
    p_user_id uuid,
    p_row_code text,
    p_col_code text,
    p_levels text[],
    p_at timestamptz DEFAULT now()
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if p_user_id is null or p_row_code is null or p_col_code is null or p_levels is null then
    return false;
  end if;
  return exists (
    select 1
      from qual.staff_matrix_entry e
      join qual.matrix_row r
        on r.section = 'plan_approval'
       and r.code = e.row_code
     where e.user_id = p_user_id
       and e.row_code = p_row_code
       and e.col_code = p_col_code
       and e.status = 'active'
       and e.revoked_at is null
       and e.valid @> coalesce(p_at, now())
       and e.level = any(p_levels)
       and r.active is true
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
    elsif p_entity_type = 'pa_document' then
      perform private.pa_assert_document_writable(p_entity_id);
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

GRANT EXECUTE ON FUNCTION pa_assert_document_writable(p_document_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_assert_document_writable(p_document_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_assert_document_writable(p_document_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_assert_document_writable(p_document_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_assert_project_submission_writable(p_project_id uuid, p_primary_job_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_assert_project_submission_writable(p_project_id uuid, p_primary_job_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_assert_project_submission_writable(p_project_id uuid, p_primary_job_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_assert_project_submission_writable(p_project_id uuid, p_primary_job_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_assert_qualified_for_revision(p_user_id uuid, p_revision_id uuid, p_at timestamp with time zone) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_assert_qualified_for_revision(p_user_id uuid, p_revision_id uuid, p_at timestamp with time zone) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_assert_qualified_for_revision(p_user_id uuid, p_revision_id uuid, p_at timestamp with time zone) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_assert_qualified_for_revision(p_user_id uuid, p_revision_id uuid, p_at timestamp with time zone) TO worker;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_document(p_pa_document_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_document(p_pa_document_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_document(p_pa_document_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_document(p_pa_document_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_document(p_pa_document_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_document(p_pa_document_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_document(p_pa_document_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_document(p_pa_document_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_document(p_pa_document_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_document(p_pa_document_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_document(p_pa_document_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_document(p_pa_document_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_letter(p_pa_letter_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_letter(p_pa_letter_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_letter(p_pa_letter_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_letter(p_pa_letter_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_letter(p_pa_letter_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_letter(p_pa_letter_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_letter(p_pa_letter_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_letter(p_pa_letter_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_letter(p_pa_letter_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_letter(p_pa_letter_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_letter(p_pa_letter_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION pa_can_read_pa_letter(p_pa_letter_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION pa_entity_scope_unit(p_entity_type text, p_entity_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_entity_scope_unit(p_entity_type text, p_entity_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION pa_entity_scope_unit(p_entity_type text, p_entity_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION pa_entity_scope_unit(p_entity_type text, p_entity_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_entity_scope_unit(p_entity_type text, p_entity_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION pa_entity_scope_unit(p_entity_type text, p_entity_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION pa_entity_scope_unit(p_entity_type text, p_entity_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_entity_scope_unit(p_entity_type text, p_entity_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_entity_scope_unit(p_entity_type text, p_entity_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION pa_entity_scope_unit(p_entity_type text, p_entity_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION pa_entity_scope_unit(p_entity_type text, p_entity_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION pa_entity_scope_unit(p_entity_type text, p_entity_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION pa_user_qualified_for_project_discipline(p_user_id uuid, p_project_id uuid, p_discipline_row_code text, p_at timestamp with time zone) TO int_auditor;

GRANT EXECUTE ON FUNCTION pa_user_qualified_for_project_discipline(p_user_id uuid, p_project_id uuid, p_discipline_row_code text, p_at timestamp with time zone) TO int_compliance;

GRANT EXECUTE ON FUNCTION pa_user_qualified_for_project_discipline(p_user_id uuid, p_project_id uuid, p_discipline_row_code text, p_at timestamp with time zone) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_user_qualified_for_project_discipline(p_user_id uuid, p_project_id uuid, p_discipline_row_code text, p_at timestamp with time zone) TO int_finance;

GRANT EXECUTE ON FUNCTION pa_user_qualified_for_project_discipline(p_user_id uuid, p_project_id uuid, p_discipline_row_code text, p_at timestamp with time zone) TO int_hr;

GRANT EXECUTE ON FUNCTION pa_user_qualified_for_project_discipline(p_user_id uuid, p_project_id uuid, p_discipline_row_code text, p_at timestamp with time zone) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_user_qualified_for_project_discipline(p_user_id uuid, p_project_id uuid, p_discipline_row_code text, p_at timestamp with time zone) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_user_qualified_for_project_discipline(p_user_id uuid, p_project_id uuid, p_discipline_row_code text, p_at timestamp with time zone) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION pa_user_qualified_for_project_discipline(p_user_id uuid, p_project_id uuid, p_discipline_row_code text, p_at timestamp with time zone) TO int_training;

GRANT EXECUTE ON FUNCTION pa_user_qualified_for_project_discipline(p_user_id uuid, p_project_id uuid, p_discipline_row_code text, p_at timestamp with time zone) TO int_viewer;

GRANT EXECUTE ON FUNCTION pa_user_qualified_for_project_discipline(p_user_id uuid, p_project_id uuid, p_discipline_row_code text, p_at timestamp with time zone) TO worker;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

ALTER TABLE upload DROP CONSTRAINT upload_entity_type_ck;

ALTER TABLE core.upload
ADD CONSTRAINT upload_entity_type_ck CHECK (entity_type IN ('survey_request'::text, 'survey_job'::text, 'pa_document'::text)) NOT VALID;

ALTER TABLE core.upload VALIDATE CONSTRAINT upload_entity_type_ck;

-- ===== schema: pa  (pgschema 1.14.1) =====

set local search_path = pa;

CREATE TABLE IF NOT EXISTS project_job (
    job_id uuid,
    project_id uuid NOT NULL,
    discipline_row_code text NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    CONSTRAINT project_job_pkey PRIMARY KEY (job_id)
);

CREATE INDEX IF NOT EXISTS project_job_project_ix ON project_job (project_id, discipline_row_code);

ALTER TABLE project_job ENABLE ROW LEVEL SECURITY;

CREATE POLICY project_job_select ON project_job FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (private.pa_can_read_project(project_id));

CREATE TABLE IF NOT EXISTS document (
    id uuid DEFAULT uuidv7(),
    project_id uuid NOT NULL,
    document_no text NOT NULL,
    title varchar(300) NOT NULL,
    discipline_row_code text NOT NULL,
    plan_type_code text,
    purpose text DEFAULT 'approval' NOT NULL,
    primary_job_id uuid NOT NULL,
    default_vessel_scope text DEFAULT 'all' NOT NULL,
    alteration_basis_kind text,
    alteration_basis_date date,
    alteration_rules_edition text,
    core_document_id uuid,
    status text DEFAULT 'active' NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT document_pkey PRIMARY KEY (id),
    CONSTRAINT document_core_uk UNIQUE (core_document_id),
    CONSTRAINT document_no_uk UNIQUE (project_id, document_no),
    CONSTRAINT document_primary_job_fk FOREIGN KEY (primary_job_id) REFERENCES project_job (job_id),
    CONSTRAINT document_alteration_ck CHECK (alteration_basis_kind IS NULL AND alteration_basis_date IS NULL AND alteration_rules_edition IS NULL OR (alteration_basis_kind IN ('alteration_contract'::text, 'submission'::text)) AND alteration_basis_date IS NOT NULL AND alteration_rules_edition IS NOT NULL AND default_vessel_scope = 'selected'::text),
    CONSTRAINT document_purpose_ck CHECK (purpose IN ('approval'::text, 'information'::text)),
    CONSTRAINT document_scope_ck CHECK (default_vessel_scope IN ('all'::text, 'selected'::text)),
    CONSTRAINT document_status_ck CHECK (status IN ('active'::text, 'cancelled'::text))
);

CREATE INDEX IF NOT EXISTS document_primary_job_ix ON document (primary_job_id);

CREATE INDEX IF NOT EXISTS document_project_status_ix ON document (project_id, status);

ALTER TABLE document ENABLE ROW LEVEL SECURITY;

CREATE POLICY document_select ON document FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (private.pa_can_read_project(project_id));

CREATE TABLE IF NOT EXISTS submission (
    id uuid DEFAULT uuidv7(),
    project_id uuid NOT NULL,
    submission_no integer NOT NULL,
    transmittal_ref text,
    submitted_by_org_id uuid,
    status text DEFAULT 'draft' NOT NULL,
    submitted_at timestamptz,
    acknowledged_at timestamptz,
    acknowledged_by uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT submission_pkey PRIMARY KEY (id),
    CONSTRAINT submission_uk UNIQUE (project_id, submission_no),
    CONSTRAINT submission_status_ck CHECK (status IN ('draft'::text, 'submitted'::text, 'acknowledged'::text))
);

CREATE INDEX IF NOT EXISTS submission_project_status_ix ON submission (project_id, status);

ALTER TABLE submission ENABLE ROW LEVEL SECURITY;

CREATE POLICY submission_select ON submission FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (private.pa_can_read_project(project_id));

CREATE TABLE IF NOT EXISTS document_revision (
    id uuid DEFAULT uuidv7(),
    document_id uuid NOT NULL,
    revision_label text NOT NULL,
    core_version_id uuid NOT NULL,
    submission_id uuid NOT NULL,
    status text DEFAULT 'submitted' NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT document_revision_pkey PRIMARY KEY (id),
    CONSTRAINT document_revision_label_uk UNIQUE (document_id, revision_label),
    CONSTRAINT document_revision_version_uk UNIQUE (core_version_id),
    CONSTRAINT document_revision_doc_fk FOREIGN KEY (document_id) REFERENCES document (id),
    CONSTRAINT document_revision_submission_fk FOREIGN KEY (submission_id) REFERENCES submission (id),
    CONSTRAINT document_revision_label_ck CHECK (revision_label ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,9}$'::text),
    CONSTRAINT document_revision_status_ck CHECK (status IN ('submitted'::text, 'under_review'::text, 'disposed'::text, 'superseded'::text, 'withdrawn'::text))
);

CREATE INDEX IF NOT EXISTS document_revision_submission_ix ON document_revision (submission_id);

ALTER TABLE document_revision ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS revision_vessel (
    revision_id uuid,
    project_vessel_id uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    CONSTRAINT revision_vessel_pk PRIMARY KEY (revision_id, project_vessel_id),
    CONSTRAINT revision_vessel_rev_fk FOREIGN KEY (revision_id) REFERENCES document_revision (id)
);

CREATE INDEX IF NOT EXISTS revision_vessel_pv_ix ON revision_vessel (project_vessel_id);

ALTER TABLE revision_vessel ENABLE ROW LEVEL SECURITY;

CREATE POLICY revision_vessel_select ON revision_vessel FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (EXISTS ( SELECT 1 FROM project_vessel pv WHERE ((pv.id = revision_vessel.project_vessel_id) AND private.pa_can_read_project(pv.project_id))));

CREATE OR REPLACE FUNCTION project_job_validate()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job_type text;
begin
  select j.job_type into v_job_type from survey.job j where j.id = new.job_id;
  if v_job_type is distinct from 'pac' then
    raise exception 'invalid_job_type' using errcode = '22023';
  end if;
  if not exists (
    select 1 from qual.matrix_row r
     where r.section = 'plan_approval'
       and r.code = new.discipline_row_code
       and r.active is true
  ) then
    raise exception 'discipline_not_plan_approval' using errcode = '22023';
  end if;
  return new;
end;
$$;

ALTER TABLE document
ADD CONSTRAINT document_core_doc_fk FOREIGN KEY (core_document_id) REFERENCES core.document (id);

ALTER TABLE document
ADD CONSTRAINT document_plan_type_fk FOREIGN KEY (plan_type_code) REFERENCES core.plan_approval_type (code);

ALTER TABLE document
ADD CONSTRAINT document_project_fk FOREIGN KEY (project_id) REFERENCES project (id);

ALTER TABLE document_revision
ADD CONSTRAINT document_revision_version_fk FOREIGN KEY (core_version_id) REFERENCES core.document_version (id);

ALTER TABLE project_job
ADD CONSTRAINT project_job_job_fk FOREIGN KEY (job_id) REFERENCES survey.job (id);

ALTER TABLE project_job
ADD CONSTRAINT project_job_project_fk FOREIGN KEY (project_id) REFERENCES project (id);

ALTER TABLE revision_vessel
ADD CONSTRAINT revision_vessel_pv_fk FOREIGN KEY (project_vessel_id) REFERENCES project_vessel (id);

ALTER TABLE submission
ADD CONSTRAINT submission_org_fk FOREIGN KEY (submitted_by_org_id) REFERENCES party.organization (id);

ALTER TABLE submission
ADD CONSTRAINT submission_project_fk FOREIGN KEY (project_id) REFERENCES project (id);

CREATE POLICY document_revision_select ON document_revision FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (EXISTS ( SELECT 1 FROM document d WHERE ((d.id = document_revision.document_id) AND private.pa_can_read_project(d.project_id))));

CREATE OR REPLACE TRIGGER document_audit
    AFTER INSERT OR UPDATE OR DELETE ON document
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER document_revision_audit
    AFTER INSERT OR UPDATE OR DELETE ON document_revision
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER document_revision_stamp
    BEFORE INSERT OR UPDATE ON document_revision
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER document_stamp
    BEFORE INSERT OR UPDATE ON document
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER project_job_audit
    AFTER INSERT OR UPDATE OR DELETE ON project_job
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER project_job_validate_trg
    BEFORE INSERT OR UPDATE ON project_job
    FOR EACH ROW
    EXECUTE FUNCTION project_job_validate();

CREATE OR REPLACE TRIGGER revision_vessel_audit
    AFTER INSERT OR UPDATE OR DELETE ON revision_vessel
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER submission_audit
    AFTER INSERT OR UPDATE OR DELETE ON submission
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER submission_stamp
    BEFORE INSERT OR UPDATE ON submission
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

REVOKE EXECUTE ON FUNCTION project_job_validate() FROM PUBLIC;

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

GRANT SELECT ON TABLE document TO worker;

GRANT SELECT ON TABLE document_revision TO ext_user;

GRANT SELECT ON TABLE document_revision TO int_auditor;

GRANT SELECT ON TABLE document_revision TO int_compliance;

GRANT SELECT ON TABLE document_revision TO int_coordinator;

GRANT SELECT ON TABLE document_revision TO int_finance;

GRANT SELECT ON TABLE document_revision TO int_hr;

GRANT SELECT ON TABLE document_revision TO int_manager;

GRANT SELECT ON TABLE document_revision TO int_surveyor;

GRANT SELECT ON TABLE document_revision TO int_sysadmin;

GRANT SELECT ON TABLE document_revision TO int_training;

GRANT SELECT ON TABLE document_revision TO int_viewer;

GRANT SELECT ON TABLE document_revision TO worker;

GRANT SELECT ON TABLE project_job TO ext_user;

GRANT SELECT ON TABLE project_job TO int_auditor;

GRANT SELECT ON TABLE project_job TO int_compliance;

GRANT SELECT ON TABLE project_job TO int_coordinator;

GRANT SELECT ON TABLE project_job TO int_finance;

GRANT SELECT ON TABLE project_job TO int_hr;

GRANT SELECT ON TABLE project_job TO int_manager;

GRANT SELECT ON TABLE project_job TO int_surveyor;

GRANT SELECT ON TABLE project_job TO int_sysadmin;

GRANT SELECT ON TABLE project_job TO int_training;

GRANT SELECT ON TABLE project_job TO int_viewer;

GRANT SELECT ON TABLE project_job TO worker;

GRANT SELECT ON TABLE revision_vessel TO ext_user;

GRANT SELECT ON TABLE revision_vessel TO int_auditor;

GRANT SELECT ON TABLE revision_vessel TO int_compliance;

GRANT SELECT ON TABLE revision_vessel TO int_coordinator;

GRANT SELECT ON TABLE revision_vessel TO int_finance;

GRANT SELECT ON TABLE revision_vessel TO int_hr;

GRANT SELECT ON TABLE revision_vessel TO int_manager;

GRANT SELECT ON TABLE revision_vessel TO int_surveyor;

GRANT SELECT ON TABLE revision_vessel TO int_sysadmin;

GRANT SELECT ON TABLE revision_vessel TO int_training;

GRANT SELECT ON TABLE revision_vessel TO int_viewer;

GRANT SELECT ON TABLE revision_vessel TO worker;

GRANT SELECT ON TABLE submission TO ext_user;

GRANT SELECT ON TABLE submission TO int_auditor;

GRANT SELECT ON TABLE submission TO int_compliance;

GRANT SELECT ON TABLE submission TO int_coordinator;

GRANT SELECT ON TABLE submission TO int_finance;

GRANT SELECT ON TABLE submission TO int_hr;

GRANT SELECT ON TABLE submission TO int_manager;

GRANT SELECT ON TABLE submission TO int_surveyor;

GRANT SELECT ON TABLE submission TO int_sysadmin;

GRANT SELECT ON TABLE submission TO int_training;

GRANT SELECT ON TABLE submission TO int_viewer;

GRANT SELECT ON TABLE submission TO worker;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION pa_document_cancel(
    p_document_id uuid,
    p_expected_row_version integer,
    p_reason text
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_doc pa.document%rowtype;
  v_proj pa.project%rowtype;
  v_new_ver int;
begin
  perform private.pa_assert_document_writable(p_document_id);

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_doc from pa.document where id = p_document_id for update;
  if v_doc.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  select * into v_proj from pa.project where id = v_doc.project_id;

  perform private.set_change_context(btrim(p_reason));

  update pa.document
     set status = 'cancelled'
   where id = p_document_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.document.cancelled',
    'success',
    'pa.document',
    p_document_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('project_id', v_doc.project_id, 'document_no', v_doc.document_no)
  );

  return v_new_ver;
end;
$$;

CREATE OR REPLACE FUNCTION pa_document_register(
    p_project_id uuid,
    p_document_no text,
    p_title text,
    p_discipline_row_code text,
    p_primary_job_id uuid,
    p_plan_type_code text DEFAULT NULL,
    p_purpose text DEFAULT 'approval',
    p_default_vessel_scope text DEFAULT 'all',
    p_alteration_basis_kind text DEFAULT NULL,
    p_alteration_basis_date date DEFAULT NULL,
    p_alteration_rules_edition text DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_pj pa.project_job%rowtype;
  v_proj pa.project%rowtype;
  v_doc_id uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Plan approval document registered');
begin
  perform private.pa_assert_project_submission_writable(p_project_id, p_primary_job_id);

  select * into v_proj from pa.project where id = p_project_id;
  select * into v_pj from pa.project_job where job_id = p_primary_job_id and project_id = p_project_id;
  if not found then
    raise exception 'primary_job_not_in_project' using errcode = '22023';
  end if;
  if v_pj.discipline_row_code <> p_discipline_row_code then
    raise exception 'primary_job_discipline_mismatch' using errcode = '22023';
  end if;
  if p_document_no is null or length(btrim(p_document_no)) < 1 then
    raise exception 'document_no_required' using errcode = '22023';
  end if;
  if p_title is null or length(btrim(p_title)) < 2 or length(btrim(p_title)) > 300 then
    raise exception 'invalid_document_title' using errcode = '22023';
  end if;
  if p_purpose not in ('approval', 'information') then
    raise exception 'invalid_document_purpose' using errcode = '22023';
  end if;
  if p_default_vessel_scope not in ('all', 'selected') then
    raise exception 'invalid_vessel_scope' using errcode = '22023';
  end if;

  perform private.set_change_context(v_reason);

  insert into pa.document (
    project_id, document_no, title, discipline_row_code, plan_type_code,
    purpose, primary_job_id, default_vessel_scope,
    alteration_basis_kind, alteration_basis_date, alteration_rules_edition, status
  )
  values (
    p_project_id, btrim(p_document_no), btrim(p_title), p_discipline_row_code, nullif(btrim(p_plan_type_code), ''),
    p_purpose, p_primary_job_id, p_default_vessel_scope,
    nullif(btrim(p_alteration_basis_kind), ''), p_alteration_basis_date, nullif(btrim(p_alteration_rules_edition), ''), 'active'
  )
  returning id into v_doc_id;

  perform private.emit_event(
    'pa.document.registered',
    'success',
    'pa.document',
    v_doc_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object(
      'project_id', p_project_id,
      'document_no', btrim(p_document_no),
      'discipline_row_code', p_discipline_row_code,
      'plan_type_code', nullif(btrim(p_plan_type_code), ''),
      'primary_job_id', p_primary_job_id
    )
  );

  return v_doc_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_document_update(
    p_document_id uuid,
    p_title text,
    p_plan_type_code text,
    p_purpose text,
    p_default_vessel_scope text,
    p_alteration_basis_kind text,
    p_alteration_basis_date date,
    p_alteration_rules_edition text,
    p_expected_row_version integer,
    p_reason text
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_doc pa.document%rowtype;
  v_proj pa.project%rowtype;
  v_new_ver int;
begin
  perform private.pa_assert_document_writable(p_document_id);

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_doc from pa.document where id = p_document_id for update;
  if v_doc.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  select * into v_proj from pa.project where id = v_doc.project_id;

  perform private.set_change_context(btrim(p_reason));

  update pa.document
     set title = btrim(p_title),
         plan_type_code = nullif(btrim(p_plan_type_code), ''),
         purpose = p_purpose,
         default_vessel_scope = p_default_vessel_scope,
         alteration_basis_kind = nullif(btrim(p_alteration_basis_kind), ''),
         alteration_basis_date = p_alteration_basis_date,
         alteration_rules_edition = nullif(btrim(p_alteration_rules_edition), '')
   where id = p_document_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.document.updated',
    'success',
    'pa.document',
    p_document_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('project_id', v_doc.project_id, 'title', btrim(p_title))
  );

  return v_new_ver;
end;
$$;

CREATE OR REPLACE FUNCTION pa_project_job_create(
    p_project_id uuid,
    p_discipline_row_code text,
    p_description text DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_proj pa.project%rowtype;
  v_applicant_org_id uuid;
  v_primary_ship_id uuid;
  v_job_id uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'PAC job created in plan approval project');
begin
  perform private.pa_assert_project_manage_access(p_project_id, 'pac.job.assign');

  select * into v_proj from pa.project where id = p_project_id for update;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.status <> 'open' then
    raise exception 'project_not_open' using errcode = '22023';
  end if;

  if p_discipline_row_code is null or not exists (
    select 1 from qual.matrix_row r
     where r.section = 'plan_approval'
       and r.code = p_discipline_row_code
       and r.active is true
  ) then
    raise exception 'discipline_not_plan_approval' using errcode = '22023';
  end if;

  select pp.org_id into v_applicant_org_id
    from pa.project_party pp
   where pp.project_id = p_project_id and pp.party_role = 'applicant'
   order by pp.created_at asc limit 1;

  select pv.ship_id into v_primary_ship_id
    from pa.project_vessel pv
   where pv.project_id = p_project_id and pv.is_active is true
   order by pv.created_at asc limit 1;

  perform private.set_change_context(v_reason, v_applicant_org_id);

  insert into survey.job (
    job_type, ship_id, org_id, office_unit_id, handling_unit_id,
    job_status, description, created_by
  )
  values (
    'pac', v_primary_ship_id, v_applicant_org_id, v_proj.office_unit_id, v_proj.handling_unit_id,
    'draft', left(coalesce(nullif(btrim(p_description), ''), v_proj.project_no || ' — ' || p_discipline_row_code), 200),
    private.uid()
  )
  returning id into v_job_id;

  insert into pa.project_job (job_id, project_id, discipline_row_code, created_by)
  values (v_job_id, p_project_id, p_discipline_row_code, private.uid());

  perform private.emit_event(
    'survey.job.created',
    'success',
    'survey_job',
    v_job_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object(
      'job_type', 'pac',
      'project_id', p_project_id,
      'discipline_row_code', p_discipline_row_code
    )
  );

  return v_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_revision_attach(
    p_submission_id uuid,
    p_document_id uuid,
    p_revision_label text,
    p_core_version_id uuid,
    p_project_vessel_ids uuid[] DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_sub pa.submission%rowtype;
  v_doc pa.document%rowtype;
  v_cv record;
  v_rev_id uuid;
  v_pv_ids uuid[];
  v_pv_id uuid;
begin
  select * into v_sub from pa.submission where id = p_submission_id for update;
  if not found then
    raise exception 'submission_not_found' using errcode = 'P0002';
  end if;
  if v_sub.status <> 'draft' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  perform private.pa_assert_document_writable(p_document_id);

  select * into v_doc from pa.document where id = p_document_id;
  if v_doc.project_id <> v_sub.project_id then
    raise exception 'document_project_mismatch' using errcode = '22023';
  end if;

  select cv.id, cd.entity_type, cd.entity_id
    into v_cv
    from core.document_version cv
    join core.document cd on cd.id = cv.document_id
   where cv.id = p_core_version_id;
  if not found or v_cv.entity_type <> 'pa_document' or v_cv.entity_id <> p_document_id then
    raise exception 'document_version_mismatch' using errcode = '22023';
  end if;

  if p_project_vessel_ids is not null and array_length(p_project_vessel_ids, 1) > 0 then
    v_pv_ids := p_project_vessel_ids;
  elsif v_doc.default_vessel_scope = 'all' then
    select coalesce(array_agg(pv.id order by pv.created_at), '{}'::uuid[])
      into v_pv_ids
      from pa.project_vessel pv
     where pv.project_id = v_doc.project_id
       and pv.is_active is true;
  else
    v_pv_ids := '{}'::uuid[];
  end if;

  if coalesce(array_length(v_pv_ids, 1), 0) = 0 then
    raise exception 'revision_vessels_required' using errcode = '22023';
  end if;

  -- Verify every vessel belongs to this project
  if exists (
    select 1 from unnest(v_pv_ids) x(id)
     where not exists (
       select 1 from pa.project_vessel pv
        where pv.id = x.id and pv.project_id = v_doc.project_id
     )
  ) then
    raise exception 'vessel_not_in_project' using errcode = '22023';
  end if;

  perform private.set_change_context('Revision attached to submission');

  begin
    insert into pa.document_revision (document_id, revision_label, core_version_id, submission_id, status)
    values (p_document_id, btrim(p_revision_label), p_core_version_id, p_submission_id, 'submitted')
    returning id into v_rev_id;
  exception when unique_violation then
    raise exception 'revision_label_conflict' using errcode = '23505';
  end;

  foreach v_pv_id in array v_pv_ids loop
    insert into pa.revision_vessel (revision_id, project_vessel_id, created_by)
    values (v_rev_id, v_pv_id, private.uid())
    on conflict do nothing;
  end loop;

  return v_rev_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_revision_detach(
    p_revision_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_rev pa.document_revision%rowtype;
  v_sub pa.submission%rowtype;
begin
  select * into v_rev from pa.document_revision where id = p_revision_id for update;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;
  select * into v_sub from pa.submission where id = v_rev.submission_id for update;
  if v_sub.status <> 'draft' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  perform private.pa_assert_document_writable(v_rev.document_id);

  perform private.set_change_context('Revision detached from draft submission');
  delete from pa.revision_vessel where revision_id = p_revision_id;
  delete from pa.document_revision where id = p_revision_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_revision_set_vessels(
    p_revision_id uuid,
    p_project_vessel_ids uuid[],
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_rev pa.document_revision%rowtype;
  v_doc pa.document%rowtype;
  v_proj pa.project%rowtype;
  v_pv_id uuid;
begin
  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  select * into v_rev from pa.document_revision where id = p_revision_id for update;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;
  if v_rev.status in ('disposed', 'superseded', 'withdrawn') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  perform private.pa_assert_document_writable(v_rev.document_id);

  select * into v_doc from pa.document where id = v_rev.document_id;
  select * into v_proj from pa.project where id = v_doc.project_id;

  if coalesce(array_length(p_project_vessel_ids, 1), 0) = 0 then
    raise exception 'revision_vessels_required' using errcode = '22023';
  end if;
  if exists (
    select 1 from unnest(p_project_vessel_ids) x(id)
     where not exists (
       select 1 from pa.project_vessel pv where pv.id = x.id and pv.project_id = v_doc.project_id
     )
  ) then
    raise exception 'vessel_not_in_project' using errcode = '22023';
  end if;

  perform private.set_change_context(btrim(p_reason));
  delete from pa.revision_vessel where revision_id = p_revision_id;
  foreach v_pv_id in array p_project_vessel_ids loop
    insert into pa.revision_vessel (revision_id, project_vessel_id, created_by)
    values (p_revision_id, v_pv_id, private.uid())
    on conflict do nothing;
  end loop;

  perform private.emit_event(
    'pa.revision.vessels_changed',
    'success',
    'pa.document_revision',
    p_revision_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('project_id', v_doc.project_id, 'project_vessel_ids', p_project_vessel_ids)
  );
end;
$$;

CREATE OR REPLACE FUNCTION pa_revision_withdraw(
    p_revision_id uuid,
    p_expected_row_version integer,
    p_reason text
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_rev pa.document_revision%rowtype;
  v_doc pa.document%rowtype;
  v_proj pa.project%rowtype;
  v_new_ver int;
begin
  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  select * into v_rev from pa.document_revision where id = p_revision_id for update;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;
  if v_rev.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_rev.status in ('disposed', 'withdrawn') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  perform private.pa_assert_document_writable(v_rev.document_id);

  select * into v_doc from pa.document where id = v_rev.document_id;
  select * into v_proj from pa.project where id = v_doc.project_id;

  perform private.set_change_context(btrim(p_reason));
  update pa.document_revision
     set status = 'withdrawn'
   where id = p_revision_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.revision.withdrawn',
    'success',
    'pa.document_revision',
    p_revision_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('project_id', v_doc.project_id, 'document_id', v_doc.id, 'revision_label', v_rev.revision_label)
  );

  return v_new_ver;
end;
$$;

CREATE OR REPLACE FUNCTION pa_submission_acknowledge(
    p_submission_id uuid,
    p_expected_row_version integer,
    p_reason text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_sub pa.submission%rowtype;
  v_proj pa.project%rowtype;
  v_new_ver int;
  v_rec record;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Submission acknowledged by PAC');
begin
  select * into v_sub from pa.submission where id = p_submission_id for update;
  if not found then
    raise exception 'submission_not_found' using errcode = 'P0002';
  end if;
  perform private.pa_assert_project_manage_access(v_sub.project_id, 'pa.project.manage');

  if v_sub.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_sub.status <> 'submitted' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  select * into v_proj from pa.project where id = v_sub.project_id;

  perform private.set_change_context(v_reason);

  update pa.submission
     set status = 'acknowledged',
         acknowledged_at = now(),
         acknowledged_by = private.uid()
   where id = p_submission_id
   returning row_version into v_new_ver;

  -- Move attached revisions from submitted -> under_review
  update pa.document_revision
     set status = 'under_review'
   where submission_id = p_submission_id
     and status = 'submitted';

  -- Enqueue one outbox row per recipient email (C10 strict single-recipient payload)
  for v_rec in
    select distinct coalesce(nullif(btrim(m.work_email), ''), nullif(btrim(u.email), '')) as email
      from pa.project_party pp
      join iam.org_membership m on m.org_id = pp.org_id
      join iam.app_user u on u.id = m.user_id
     where pp.project_id = v_sub.project_id
       and pp.party_role = 'applicant'
       and m.revoked_at is null
       and m.valid @> now()
       and u.status = 'active'
       and coalesce(nullif(btrim(m.work_email), ''), nullif(btrim(u.email), '')) is not null
  loop
    insert into core.outbox (kind, payload, status, created_by)
    values (
      'pa_submission_acknowledged_email',
      jsonb_build_object(
        'recipient', v_rec.email,
        'projectId', v_sub.project_id,
        'projectNo', v_proj.project_no,
        'submissionId', v_sub.id,
        'submissionNo', v_sub.submission_no
      ),
      'pending',
      private.uid()
    );
  end loop;

  perform private.emit_event(
    'pa.submission.acknowledged',
    'success',
    'pa.submission',
    p_submission_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object('project_id', v_sub.project_id, 'submission_no', v_sub.submission_no)
  );

  return v_new_ver;
end;
$$;

CREATE OR REPLACE FUNCTION pa_submission_create(
    p_project_id uuid,
    p_transmittal_ref text DEFAULT NULL,
    p_submitted_by_org_id uuid DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_proj pa.project%rowtype;
  v_next_no int;
  v_org_id uuid := p_submitted_by_org_id;
  v_sub_id uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Submission draft created');
begin
  perform private.pa_assert_project_submission_writable(p_project_id);

  select * into v_proj from pa.project where id = p_project_id for update;

  if private.active_role() = 'ext_user' then
    if v_org_id is null then
      select pp.org_id into v_org_id
        from pa.project_party pp
       where pp.project_id = p_project_id
         and pp.party_role in ('applicant', 'designer')
         and pp.org_id = any(private.my_writable_org_ids())
       order by pp.created_at asc limit 1;
    elsif not (v_org_id = any(private.my_writable_org_ids())) then
      raise exception 'unauthorized' using errcode = '42501';
    end if;
  elsif v_org_id is null then
    select pp.org_id into v_org_id
      from pa.project_party pp
     where pp.project_id = p_project_id and pp.party_role = 'applicant'
     order by pp.created_at asc limit 1;
  end if;

  select coalesce(max(s.submission_no), 0) + 1 into v_next_no
    from pa.submission s
   where s.project_id = p_project_id;

  perform private.set_change_context(v_reason);

  insert into pa.submission (project_id, submission_no, transmittal_ref, submitted_by_org_id, status)
  values (p_project_id, v_next_no, nullif(btrim(p_transmittal_ref), ''), v_org_id, 'draft')
  returning id into v_sub_id;

  return v_sub_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_submission_submit(
    p_submission_id uuid,
    p_expected_row_version integer,
    p_reason text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_sub pa.submission%rowtype;
  v_proj pa.project%rowtype;
  v_rev_count int;
  v_new_ver int;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Submission submitted');
begin
  select * into v_sub from pa.submission where id = p_submission_id for update;
  if not found then
    raise exception 'submission_not_found' using errcode = 'P0002';
  end if;
  if v_sub.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_sub.status <> 'draft' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  perform private.pa_assert_project_submission_writable(v_sub.project_id);

  select * into v_proj from pa.project where id = v_sub.project_id;

  select count(*)::int into v_rev_count
    from pa.document_revision r
   where r.submission_id = p_submission_id;
  if v_rev_count = 0 then
    raise exception 'submission_empty' using errcode = '22023';
  end if;

  -- Every attached revision must have a clean scan_status
  if exists (
    select 1
      from pa.document_revision r
      join core.document_version cv on cv.id = r.core_version_id
     where r.submission_id = p_submission_id
       and cv.scan_status <> 'clean'
  ) then
    raise exception 'revision_not_clean' using errcode = '22023';
  end if;

  perform private.set_change_context(v_reason);

  update pa.submission
     set status = 'submitted',
         submitted_at = now()
   where id = p_submission_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.submission.submitted',
    'success',
    'pa.submission',
    p_submission_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object('project_id', v_sub.project_id, 'submission_no', v_sub.submission_no, 'revision_count', v_rev_count)
  );

  return v_new_ver;
end;
$$;

CREATE OR REPLACE VIEW pa_document_revisions WITH (security_invoker=true) AS
 SELECT r.id,
    r.document_id,
    d.project_id,
    d.document_no,
    d.title AS document_title,
    d.discipline_row_code,
    d.plan_type_code,
    d.primary_job_id,
    r.revision_label,
    r.core_version_id,
    cv.document_id AS core_document_id,
    cv.revision_no AS core_revision_no,
    cv.file_name,
    cv.mime_type,
    cv.byte_size,
    cv.scan_status,
    cv.storage_path,
    r.submission_id,
    sub.submission_no,
    sub.status AS submission_status,
    r.status,
    COALESCE(( SELECT array_agg(rv.project_vessel_id ORDER BY rv.project_vessel_id) AS array_agg
           FROM pa.revision_vessel rv
          WHERE rv.revision_id = r.id), '{}'::uuid[]) AS project_vessel_ids,
    ( SELECT count(*)::integer AS count
           FROM pa.revision_vessel rv
          WHERE rv.revision_id = r.id) AS vessel_count,
    r.created_at,
    r.created_by,
    r.updated_at,
    r.updated_by,
    r.row_version
   FROM pa.document_revision r
     JOIN pa.document d ON d.id = r.document_id
     JOIN core.document_version cv ON cv.id = r.core_version_id
     JOIN pa.submission sub ON sub.id = r.submission_id;

CREATE OR REPLACE VIEW pa_documents WITH (security_invoker=true) AS
 SELECT d.id,
    d.project_id,
    p.project_no,
    d.document_no,
    d.title,
    d.discipline_row_code,
    mr.label AS discipline_label,
    d.plan_type_code,
    pat.name AS plan_type_name,
    d.plan_type_code IS NOT NULL AS is_statutory,
    d.purpose,
    d.primary_job_id,
    j.description AS primary_job_description,
    d.default_vessel_scope,
    d.alteration_basis_kind,
    d.alteration_basis_date,
    d.alteration_rules_edition,
    d.core_document_id,
    d.status,
    ( SELECT count(*)::integer AS count
           FROM pa.document_revision r
          WHERE r.document_id = d.id) AS revision_count,
    ( SELECT r.revision_label
           FROM pa.document_revision r
          WHERE r.document_id = d.id
          ORDER BY r.created_at DESC
         LIMIT 1) AS latest_revision_label,
    ( SELECT r.status
           FROM pa.document_revision r
          WHERE r.document_id = d.id
          ORDER BY r.created_at DESC
         LIMIT 1) AS latest_revision_status,
    d.created_at,
    d.created_by,
    d.updated_at,
    d.updated_by,
    d.row_version
   FROM pa.document d
     JOIN pa.project p ON p.id = d.project_id
     JOIN survey.job j ON j.id = d.primary_job_id
     LEFT JOIN qual.matrix_row mr ON mr.section = 'plan_approval'::text AND mr.code = d.discipline_row_code
     LEFT JOIN core.plan_approval_type pat ON pat.code = d.plan_type_code;

CREATE OR REPLACE VIEW pa_project_jobs WITH (security_invoker=true) AS
 SELECT pj.job_id,
    pj.project_id,
    p.project_no,
    p.title AS project_title,
    pj.discipline_row_code,
    mr.label AS discipline_label,
    j.job_type,
    j.job_status,
    j.description,
    j.office_unit_id,
    j.handling_unit_id,
    j.lead_user_id,
    private.user_display_name(j.lead_user_id) AS lead_user_name,
    j.reviewer_user_id,
    private.user_display_name(j.reviewer_user_id) AS reviewer_user_name,
    j.created_at,
    j.updated_at,
    j.row_version
   FROM pa.project_job pj
     JOIN pa.project p ON p.id = pj.project_id
     JOIN survey.job j ON j.id = pj.job_id
     LEFT JOIN qual.matrix_row mr ON mr.section = 'plan_approval'::text AND mr.code = pj.discipline_row_code;

CREATE OR REPLACE VIEW pa_submissions WITH (security_invoker=true) AS
 SELECT s.id,
    s.project_id,
    p.project_no,
    s.submission_no,
    s.transmittal_ref,
    s.submitted_by_org_id,
    o.name AS submitted_by_org_name,
    s.status,
    s.submitted_at,
    s.acknowledged_at,
    s.acknowledged_by,
    private.user_display_name(s.acknowledged_by) AS acknowledged_by_name,
    ( SELECT count(*)::integer AS count
           FROM pa.document_revision r
          WHERE r.submission_id = s.id) AS revision_count,
    s.created_at,
    s.created_by,
    s.updated_at,
    s.updated_by,
    s.row_version
   FROM pa.submission s
     JOIN pa.project p ON p.id = s.project_id
     LEFT JOIN party.organization o ON o.id = s.submitted_by_org_id;

CREATE OR REPLACE VIEW staff_pa_qualifications WITH (security_invoker=true) AS
 SELECT e.user_id,
    u.display_name,
    e.row_code AS discipline_row_code,
    r.label AS discipline_label,
    e.col_code AS scope_col_code,
    c.label AS scope_col_label,
    e.level,
    e.status,
    lower(e.valid) AS valid_from,
    upper(e.valid) AS valid_to
   FROM qual.staff_matrix_entry e
     JOIN iam.app_user u ON u.id = e.user_id
     JOIN qual.matrix_row r ON r.section = 'plan_approval'::text AND r.code = e.row_code
     JOIN qual.matrix_column c ON c.section = 'plan_approval'::text AND c.code = e.col_code
  WHERE true AND e.status = 'active'::text AND e.revoked_at IS NULL AND e.valid @> now() AND r.active IS TRUE;

REVOKE EXECUTE ON FUNCTION pa_document_cancel(p_document_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_document_register(p_project_id uuid, p_document_no text, p_title text, p_discipline_row_code text, p_primary_job_id uuid, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_document_update(p_document_id uuid, p_title text, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_project_job_create(p_project_id uuid, p_discipline_row_code text, p_description text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_revision_attach(p_submission_id uuid, p_document_id uuid, p_revision_label text, p_core_version_id uuid, p_project_vessel_ids uuid[]) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_revision_detach(p_revision_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_revision_set_vessels(p_revision_id uuid, p_project_vessel_ids uuid[], p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_revision_withdraw(p_revision_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_submission_acknowledge(p_submission_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_submission_create(p_project_id uuid, p_transmittal_ref text, p_submitted_by_org_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_submission_submit(p_submission_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION document_create_version(
    p_entity_type text,
    p_entity_id uuid,
    p_doc_type text,
    p_title text,
    p_file_name text,
    p_mime_type text,
    p_byte_size bigint,
    p_sha256 bytea,
    p_storage_path text,
    p_upload_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_doc_id uuid;
  v_rev int;
  v_version_id uuid;
  v_req survey.survey_request;
  v_job survey.job;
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
  elsif p_entity_type = 'pa_document' then
    if not private.is_worker() then
      perform private.pa_assert_document_writable(p_entity_id);
    end if;
  elsif p_entity_type = 'pa_letter' then
    if not private.is_worker() then
      raise exception 'insufficient_privilege: pa_letter documents are worker-only' using errcode = '42501';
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
    if v_upload.sha256 is null
       or v_upload.byte_size is null
       or v_upload.mime_type is null
       or v_upload.sha256 <> p_sha256
       or v_upload.byte_size <> p_byte_size
       or v_upload.mime_type <> p_mime_type then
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

  if p_entity_type = 'pa_document' then
    update pa.document
       set core_document_id = coalesce(core_document_id, v_doc_id)
     where id = p_entity_id;
  end if;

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

CREATE OR REPLACE FUNCTION document_version_promote(
    p_version_id uuid,
    p_storage_path text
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
  elsif v_doc.entity_type = 'survey_job' then
    select * into v_job from survey.job where id = v_doc.entity_id;
    if not found then
      raise exception 'job_not_found' using errcode = 'P0002';
    end if;
    if v_role <> 'int_sysadmin' and not private.is_worker() then
      if not (
        v_job.office_unit_id = any (private.my_handling_offices())
        or (v_job.handling_unit_id is not null and v_job.handling_unit_id = any (private.my_handling_offices()))
      ) then
        perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
      end if;
    end if;
  elsif v_doc.entity_type in ('pa_document', 'pa_letter') then
    if not private.is_worker() and v_role <> 'int_sysadmin' then
      if v_doc.entity_type = 'pa_document' then
        perform private.pa_assert_document_writable(v_doc.entity_id);
      else
        raise exception 'insufficient_privilege' using errcode = '42501';
      end if;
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
    case when v_doc.entity_type = 'survey_request' then v_req.office_unit_id when v_doc.entity_type = 'survey_job' then coalesce(v_job.handling_unit_id, v_job.office_unit_id) when v_doc.entity_type in ('pa_document', 'pa_letter') then private.pa_entity_scope_unit(v_doc.entity_type, v_doc.entity_id) else null end,
    null,
    jsonb_build_object(
      'document_id', v_version.document_id,
      'storage_path', p_storage_path
    )
  );
end;
$$;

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
  perform private.assert_job_assignee_eligible(v_job.job_type, p_lead_user_id, 'lead', v_lead_grade, p_job_id);
  perform private.assert_job_assignee_eligible(v_job.job_type, p_reviewer_user_id, 'reviewer', v_lead_grade, p_job_id);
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

CREATE OR REPLACE FUNCTION job_assignable_staff(
    p_job_id uuid
)
RETURNS TABLE(id uuid, display_name text, unit_id uuid, unit_code text, unit_name text, job_title_code text, job_title_label text, job_family text, grade integer, scope_tier text, can_lead boolean, can_review boolean, has_countersign_qual boolean, has_release_qual boolean, qualifications text[], monitoring_status text, next_monitoring_due date, flag_codes text[], matrix_match_status text, matrix_matched_cells text[], matrix_missing_cells text[], has_suspended_matrix boolean)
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
      sme.user_id,
      array_agg(distinct sme.row_code || ':' || sme.col_code || ':' || sme.level order by sme.row_code || ':' || sme.col_code || ':' || sme.level) as qual_codes,
      coalesce(bool_or(r.section in ('class', 'class_module', 'statutory') and sme.level in ('Q', 'L')), false) as has_survey_release,
      coalesce(bool_or(r.section in ('class', 'class_module', 'statutory') and sme.level = 'L'), false) as has_survey_countersign,
      coalesce(bool_or(r.code in ('ISM', 'ISPS', 'MLC') and sme.level in ('Q', 'L')), false) as has_audit_release,
      coalesce(bool_or(r.section = 'plan_approval' and sme.level in ('Q', 'L')), false) as has_any_pa_qual
    from qual.staff_matrix_entry sme
    join qual.matrix_row r on r.code = sme.row_code
    where sme.revoked_at is null
      and sme.status = 'active'
      and sme.valid @> now()
    group by sme.user_id
  ),
  active_flags as (
    select
      fa.user_id,
      array_agg(distinct fa.flag_code order by fa.flag_code) as flag_codes
    from qual.flag_authorization fa
    where fa.authority_kind = 'flag_state'
      and fa.status = 'active'
      and fa.revoked_at is null
      and fa.valid @> now()
    group by fa.user_id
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
          and coalesce((
            select private.pa_user_qualified_for_project_discipline(u.id, pj.project_id, pj.discipline_row_code)
              from pa.project_job pj where pj.job_id = p_job_id
          ), coalesce(aq.has_any_pa_qual, false))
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
          and coalesce((
            select private.pa_user_qualified_for_project_discipline(u.id, pj.project_id, pj.discipline_row_code)
              from pa.project_job pj where pj.job_id = p_job_id
          ), coalesce(aq.has_any_pa_qual, false))
        when v_job.job_type = 'mc_testing' then
          (coalesce(ap.job_family, '') in ('survey', 'mts', 'plan') or coalesce(ar.has_surveyor_role, false))
        when v_job.job_type = 'manual_support' then
          (coalesce(ap.job_family, '') in ('office_admin', 'survey', 'audit', 'management', 'mts', 'plan') or coalesce(ar.has_ops_role, false))
        else false
      end as can_review,
      coalesce(aq.has_survey_countersign, false) as has_countersign_qual,
      case
        when v_job.job_type = 'audit' then coalesce(aq.has_audit_release, false)
        when v_job.job_type = 'pac' then coalesce((
            select private.pa_user_qualified_for_project_discipline(u.id, pj.project_id, pj.discipline_row_code)
              from pa.project_job pj where pj.job_id = p_job_id
          ), coalesce(aq.has_any_pa_qual, false))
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
      ), '{}'::text[]) as matrix_missing_cells,
      exists (
        select 1
          from qual.staff_matrix_entry smes
         where smes.user_id = u.id
           and smes.status = 'suspended'
           and smes.revoked_at is null
      ) as has_suspended_matrix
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
    e.matrix_missing_cells,
    e.has_suspended_matrix
  from evaluated e
  where e.can_lead or e.can_review
  order by
    case e.scope_tier when 'station' then 1 when 'region' then 2 else 3 end asc,
    coalesce(e.grade, -1) desc,
    e.display_name asc;
end;
$$;

CREATE OR REPLACE FUNCTION job_create(
    p_job_type text,
    p_office_unit_id uuid,
    p_ship_id uuid DEFAULT NULL,
    p_org_id uuid DEFAULT NULL,
    p_parent_job_id uuid DEFAULT NULL,
    p_handling_unit_id uuid DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_location text DEFAULT NULL,
    p_staged_payload jsonb DEFAULT NULL,
    p_reason text DEFAULT 'Job created'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.active_role();
  v_job_id uuid;
  v_handling_unit_id uuid := p_handling_unit_id;
  v_parent survey.job;
  v_action_kind text;
  v_ship_id uuid := p_ship_id;
  v_org_id uuid := p_org_id;
begin
  if p_job_type = 'pac' then
    raise exception 'pac_job_requires_project' using errcode = '22023';
  end if;
  if p_job_type not in ('survey', 'audit', 'mc_testing', 'newbuilding', 'manual_support') then
    raise exception 'invalid_job_type' using errcode = '22023';
  end if;

  if v_role in ('ext_user', 'int_viewer', 'int_compliance', 'int_hr', 'int_finance') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if p_job_type = 'manual_support' then
    perform private.assert_not_break_glass('manual_support.execute');
    if v_role = 'int_sysadmin' then
      raise exception 'insufficient_privilege: sysadmin cannot execute manual_support mutations' using errcode = '42501';
    end if;
    perform private.assert_authority('manual_support.execute');
    if p_staged_payload is not null then
      v_action_kind := p_staged_payload ->> 'action_kind';
      if v_action_kind is null or v_action_kind not in (
        'ship_status_change', 'finding_issue', 'finding_update', 'finding_close', 'finding_delete', 'class_admission_final_entry'
      ) then
        raise exception 'invalid_manual_support_action_kind' using errcode = '22023';
      end if;
    end if;
  end if;

  if p_parent_job_id is not null then
    select * into v_parent from survey.job where id = p_parent_job_id;
    if not found then
      raise exception 'parent_job_not_found' using errcode = 'P0002';
    end if;
    v_ship_id := coalesce(v_ship_id, v_parent.ship_id);
    v_org_id := coalesce(v_org_id, v_parent.org_id);
  end if;

  if v_ship_id is null and v_org_id is null then
    raise exception 'job_target_required: ship_id or org_id must be provided' using errcode = '22023';
  end if;

  if p_job_type = 'mc_testing' and v_org_id is null then
    raise exception 'mc_testing_requires_org_id' using errcode = '22023';
  end if;

  if v_handling_unit_id is null then
    v_handling_unit_id := private.resolve_job_handling_unit(p_job_type, p_office_unit_id);
  end if;

  if v_role <> 'int_sysadmin' then
    if not (
      p_office_unit_id = any (private.my_handling_offices())
      or (v_handling_unit_id is not null and v_handling_unit_id = any (private.my_handling_offices()))
    ) then
      perform private.assert_in_scope(p_office_unit_id);
    end if;
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Job created'), v_org_id);

  insert into survey.job (
    job_type, parent_job_id, ship_id, org_id, office_unit_id, handling_unit_id,
    job_status, description, location, staged_payload, created_by
  ) values (
    p_job_type, p_parent_job_id, v_ship_id, v_org_id, p_office_unit_id, v_handling_unit_id,
    'draft', left(p_description, 200), left(p_location, 100), p_staged_payload, private.uid()
  ) returning id into v_job_id;

  perform private.emit_event(
    'survey.job.created', 'success', 'survey_job', v_job_id, coalesce(v_handling_unit_id, p_office_unit_id),
    coalesce(nullif(btrim(p_reason), ''), 'Job created'),
    jsonb_build_object(
      'job_type', p_job_type,
      'parent_job_id', p_parent_job_id,
      'ship_id', v_ship_id,
      'org_id', v_org_id,
      'office_unit_id', p_office_unit_id,
      'handling_unit_id', v_handling_unit_id
    )
  );

  return v_job_id;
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
  perform private.assert_job_assignee_eligible(v_job.job_type, p_new_lead_user_id, 'lead', v_lead_grade, p_job_id);
  perform private.assert_job_competence(p_job_id, p_new_lead_user_id, 'lead');
  if v_job.reviewer_user_id is not null then
    perform private.assert_job_assignee_eligible(v_job.job_type, v_job.reviewer_user_id, 'reviewer', v_lead_grade, p_job_id);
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
  perform private.assert_job_assignee_eligible(v_job.job_type, p_new_reviewer_user_id, 'reviewer', v_lead_grade, p_job_id);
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

CREATE OR REPLACE FUNCTION job_review_submit(
    p_job_id uuid,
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
  v_job survey.job;
  v_round_no int;
  v_changed int;
  v_lead_grade int;
  v_reviewer_grade int;
  v_action_kind text;
  v_target_id uuid;
  v_new_status text;
  v_old_ship_status text;
  v_created_finding_id uuid;
begin
  if p_decision not in ('approve', 'request_revision') then
    raise exception 'invalid_review_decision' using errcode = '22023';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_decision = 'request_revision' and (p_notes is null or btrim(p_notes) = '') then
    raise exception 'review_notes_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status <> 'pending_review' then
    raise exception 'invalid_state_transition: job must be in pending_review' using errcode = '22023';
  end if;

  -- Four-eyes & co-participant SoD checks
  if v_job.reviewer_user_id is null or private.uid() <> v_job.reviewer_user_id then
    raise exception 'only_designated_reviewer_can_review' using errcode = '42501';
  end if;
  if v_job.lead_user_id = private.uid() then
    raise exception 'lead_cannot_review_own_job' using errcode = '42501';
  end if;
  if exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = private.uid()
  ) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;

  if v_job.job_type = 'manual_support' then
    perform private.assert_not_break_glass('manual_support.approve');
    if private.active_role() = 'int_sysadmin' then
      raise exception 'insufficient_privilege: sysadmin cannot approve manual_support' using errcode = '42501';
    end if;
    perform private.assert_authority('manual_support.approve');
  elsif v_job.job_type = 'pac' then
    perform private.assert_not_break_glass('pac.job.review');
    perform private.assert_authority('pac.job.review');
  else
    perform private.assert_not_break_glass('survey.job.review');
    perform private.assert_authority('survey.job.review');
  end if;

  -- Re-verify reviewer grade and active qualification at sign-off (ADR-0029 §3.4)
  v_lead_grade := private.user_active_grade(v_job.lead_user_id);
  v_reviewer_grade := private.user_active_grade(private.uid());
  if v_lead_grade is not null and v_lead_grade <= 1 and coalesce(v_reviewer_grade, 0) < 3 then
    raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
  end if;
  perform private.assert_job_assignee_eligible(v_job.job_type, private.uid(), 'reviewer', v_lead_grade, p_job_id);

  perform private.set_change_context(p_reason, v_job.org_id);

  select coalesce(max(round_no), 0) + 1 into v_round_no
    from survey.job_review
   where job_id = p_job_id;

  insert into survey.job_review (
    job_id, round_no, reviewer_user_id, decision, reason, notes, created_by
  ) values (
    p_job_id, v_round_no, private.uid(), p_decision, p_reason, p_notes, private.uid()
  );

  if p_decision = 'request_revision' then
    update survey.job
       set job_status = 'executing',
           review_status = 'revision_requested',
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = p_job_id
       and row_version = p_expected_row_version;
    get diagnostics v_changed = row_count;
    if v_changed <> 1 then
      raise exception 'workflow_conflict' using errcode = '40001';
    end if;

    perform private.emit_event(
      'survey.job.revision_requested', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('round_no', v_round_no, 'notes', p_notes)
    );
    return p_job_id;
  end if;

  -- Decision = 'approve'
  if v_job.job_type = 'manual_support' then
    if not exists (
      select 1
        from core.document d
       where d.entity_type = 'survey_job'
         and d.entity_id = p_job_id
         and d.status = 'active'
         and private.document_latest_version_clean(d.id)
    ) then
      raise exception 'clean_supporting_document_required' using errcode = '22023';
    end if;

    v_action_kind := coalesce(v_job.staged_payload ->> 'action_kind', '');
    if v_action_kind = 'ship_status_change' then
      v_target_id := coalesce((v_job.staged_payload ->> 'ship_id')::uuid, v_job.ship_id);
      v_new_status := v_job.staged_payload ->> 'new_status';
      if v_target_id is null or v_new_status is null then
        raise exception 'invalid_staged_payload: ship_id and new_status required' using errcode = '22023';
      end if;
      if v_job.ship_id is not null and v_target_id <> v_job.ship_id then
        raise exception 'staged_payload_ship_mismatch' using errcode = '22023';
      end if;
      select status into v_old_ship_status from fleet.ship where id = v_target_id for update;
      if not found then
        raise exception 'ship_not_found' using errcode = 'P0002';
      end if;
      perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_target_id));
      update fleet.ship
         set status = v_new_status,
             updated_by = private.uid()
       where id = v_target_id;
      perform private.emit_event(
        'fleet.ship.status_changed', 'success', 'ship', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('previous_status', v_old_ship_status, 'new_status', v_new_status, 'manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_issue' then
      v_target_id := coalesce((v_job.staged_payload ->> 'ship_id')::uuid, v_job.ship_id);
      if v_job.ship_id is not null and v_target_id is not null and v_target_id <> v_job.ship_id then
        raise exception 'staged_payload_ship_mismatch' using errcode = '22023';
      end if;
      if v_target_id is not null then
        perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_target_id));
      end if;
      insert into fleet.finding_comment (
        ship_id, org_id, finding_type, is_private, date_issued, place_issued,
        due_date, status, subject, body, regulatory_reference, severity,
        raised_by, created_by
      ) values (
        coalesce((v_job.staged_payload ->> 'ship_id')::uuid, v_job.ship_id),
        coalesce((v_job.staged_payload ->> 'org_id')::uuid, v_job.org_id),
        coalesce(v_job.staged_payload ->> 'finding_type', 'CO'),
        coalesce((v_job.staged_payload ->> 'is_private')::boolean, false),
        coalesce((v_job.staged_payload ->> 'date_issued')::date, current_date),
        v_job.staged_payload ->> 'place_issued',
        (v_job.staged_payload ->> 'due_date')::date,
        coalesce(v_job.staged_payload ->> 'status', 'A'),
        coalesce(v_job.staged_payload ->> 'subject', 'Manual-support finding'),
        coalesce(v_job.staged_payload ->> 'body', p_reason),
        v_job.staged_payload ->> 'regulatory_reference',
        v_job.staged_payload ->> 'severity',
        v_job.lead_user_id,
        private.uid()
      ) returning id into v_created_finding_id;
      perform private.emit_event(
        'fleet.finding.created', 'success', 'finding_comment', v_created_finding_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_update' then
      v_target_id := (v_job.staged_payload ->> 'finding_id')::uuid;
      if v_target_id is null then
        raise exception 'invalid_staged_payload: finding_id required' using errcode = '22023';
      end if;
      if not exists (
        select 1 from fleet.finding_comment fc
         where fc.id = v_target_id
           and (v_job.ship_id is null or fc.ship_id = v_job.ship_id)
      ) then
        raise exception 'finding_comment_ship_mismatch' using errcode = '22023';
      end if;
      if exists (select 1 from fleet.finding_comment fc where fc.id = v_target_id and fc.ship_id is not null) then
        perform private.assert_ship_in_scope((
          select s.responsible_office_unit_id
            from fleet.finding_comment fc
            join fleet.ship s on s.id = fc.ship_id
           where fc.id = v_target_id
        ));
      end if;
      update fleet.finding_comment
         set subject = coalesce(v_job.staged_payload ->> 'subject', subject),
             body = coalesce(v_job.staged_payload ->> 'body', body),
             due_date = coalesce((v_job.staged_payload ->> 'due_date')::date, due_date),
             postponed_due_date = coalesce((v_job.staged_payload ->> 'postponed_due_date')::date, postponed_due_date),
             status = coalesce(v_job.staged_payload ->> 'status', status),
             regulatory_reference = coalesce(v_job.staged_payload ->> 'regulatory_reference', regulatory_reference),
             severity = coalesce(v_job.staged_payload ->> 'severity', severity),
             updated_by = private.uid()
       where id = v_target_id;
      if not found then
        raise exception 'finding_comment_not_found' using errcode = 'P0002';
      end if;
      perform private.emit_event(
        'fleet.finding.updated', 'success', 'finding_comment', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_close' then
      v_target_id := (v_job.staged_payload ->> 'finding_id')::uuid;
      if v_target_id is null then
        raise exception 'invalid_staged_payload: finding_id required' using errcode = '22023';
      end if;
      if not exists (
        select 1 from fleet.finding_comment fc
         where fc.id = v_target_id
           and (v_job.ship_id is null or fc.ship_id = v_job.ship_id)
      ) then
        raise exception 'finding_comment_ship_mismatch' using errcode = '22023';
      end if;
      if exists (select 1 from fleet.finding_comment fc where fc.id = v_target_id and fc.ship_id is not null) then
        perform private.assert_ship_in_scope((
          select s.responsible_office_unit_id
            from fleet.finding_comment fc
            join fleet.ship s on s.id = fc.ship_id
           where fc.id = v_target_id
        ));
      end if;
      update fleet.finding_comment
         set status = 'C',
             closed_by = private.uid(),
             closed_at = now(),
             closing_job_id = p_job_id,
             is_active = false,
             updated_by = private.uid()
       where id = v_target_id;
      if not found then
        raise exception 'finding_comment_not_found' using errcode = 'P0002';
      end if;
      perform private.emit_event(
        'fleet.finding.closed', 'success', 'finding_comment', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_delete' then
      v_target_id := (v_job.staged_payload ->> 'finding_id')::uuid;
      update fleet.finding_comment
         set status = 'X',
             closed_by = private.uid(),
             closed_at = now(),
             closing_job_id = p_job_id,
             is_active = false,
             updated_by = private.uid()
       where id = v_target_id;
      if not found then
        raise exception 'finding_comment_not_found' using errcode = 'P0002';
      end if;
      perform private.emit_event(
        'fleet.finding.deleted', 'success', 'finding_comment', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'class_admission_final_entry' then
      declare
        v_adm_id uuid := (v_job.staged_payload ->> 'assessment_id')::uuid;
        v_adm survey.class_admission_assessment;
        v_ft_exp date := nullif(btrim(coalesce(v_job.staged_payload ->> 'full_term_expiry_date', '')), '')::date;
        v_upgrade_stat boolean := coalesce((v_job.staged_payload ->> 'upgrade_interim_statutory')::boolean, true);
        v_dec_basis text := coalesce(nullif(btrim(v_job.staged_payload ->> 'decision_basis'), ''), p_reason);
      begin
        if v_adm_id is null then
          raise exception 'invalid_staged_payload: assessment_id required' using errcode = '22023';
        end if;
        select * into v_adm from survey.class_admission_assessment where id = v_adm_id;
        if not found then
          raise exception 'class_admission_not_found' using errcode = 'P0002';
        end if;
        if v_job.ship_id is not null and v_adm.ship_id <> v_job.ship_id then
          raise exception 'staged_payload_ship_mismatch' using errcode = '22023';
        end if;

        perform set_config('mms.internal_ms_job_final_entry', '1', true);
        perform api.class_admission_decide(
          p_assessment_id => v_adm.id,
          p_decision => 'final_entry',
          p_effective_date => current_date,
          p_decision_basis => v_dec_basis,
          p_expected_version => v_adm.row_version,
          p_decision_document_id => null,
          p_full_term_expiry_date => v_ft_exp,
          p_upgrade_interim_statutory => v_upgrade_stat
        );
      end;
    else
      raise exception 'invalid_manual_support_action_kind' using errcode = '22023';
    end if;

    update survey.job
       set job_status = 'completed',
           review_status = 'approved',
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = p_job_id
       and row_version = p_expected_row_version;
    get diagnostics v_changed = row_count;
    if v_changed <> 1 then
      raise exception 'workflow_conflict' using errcode = '40001';
    end if;

    perform private.emit_event(
      'survey.job.review_approved', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('round_no', v_round_no, 'action_kind', v_action_kind, 'notes', p_notes)
    );
    perform private.emit_event(
      'survey.job.completed', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('job_type', 'manual_support', 'action_kind', v_action_kind)
    );
  else
    update survey.job
       set job_status = 'approved',
           review_status = 'approved',
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = p_job_id
       and row_version = p_expected_row_version;
    get diagnostics v_changed = row_count;
    if v_changed <> 1 then
      raise exception 'workflow_conflict' using errcode = '40001';
    end if;

    -- ADR-0039 (R3): breakdown crediting now executes atomically in private.post_released_report at release.

    perform private.emit_event(
      'survey.job.review_approved', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('round_no', v_round_no, 'notes', p_notes)
    );
  end if;

  return p_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION upload_enqueue_scan(
    p_version_id uuid
)
RETURNS uuid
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
  elsif v_doc.entity_type = 'survey_job' then
    select * into v_job from survey.job where id = v_doc.entity_id;
    if not found then
      raise exception 'job_not_found' using errcode = 'P0002';
    end if;
    if v_role = 'ext_user' then
      raise exception 'unauthorized' using errcode = '42501';
    elsif v_role <> 'int_sysadmin' then
      if not (
        v_job.office_unit_id = any (private.my_handling_offices())
        or (v_job.handling_unit_id is not null and v_job.handling_unit_id = any (private.my_handling_offices()))
      ) then
        perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
      end if;
    end if;
  elsif v_doc.entity_type = 'pa_document' then
    if not private.is_worker() and v_role <> 'int_sysadmin' then
      perform private.pa_assert_document_writable(v_doc.entity_id);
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

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION pa_document_cancel(p_document_id uuid, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_document_cancel(p_document_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_document_cancel(p_document_id uuid, p_expected_row_version integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_document_register(p_project_id uuid, p_document_no text, p_title text, p_discipline_row_code text, p_primary_job_id uuid, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_document_register(p_project_id uuid, p_document_no text, p_title text, p_discipline_row_code text, p_primary_job_id uuid, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_document_register(p_project_id uuid, p_document_no text, p_title text, p_discipline_row_code text, p_primary_job_id uuid, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_document_register(p_project_id uuid, p_document_no text, p_title text, p_discipline_row_code text, p_primary_job_id uuid, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_document_update(p_document_id uuid, p_title text, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_expected_row_version integer, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_document_update(p_document_id uuid, p_title text, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_document_update(p_document_id uuid, p_title text, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_document_update(p_document_id uuid, p_title text, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_expected_row_version integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_project_job_create(p_project_id uuid, p_discipline_row_code text, p_description text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_project_job_create(p_project_id uuid, p_discipline_row_code text, p_description text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_revision_attach(p_submission_id uuid, p_document_id uuid, p_revision_label text, p_core_version_id uuid, p_project_vessel_ids uuid[]) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_revision_attach(p_submission_id uuid, p_document_id uuid, p_revision_label text, p_core_version_id uuid, p_project_vessel_ids uuid[]) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_revision_attach(p_submission_id uuid, p_document_id uuid, p_revision_label text, p_core_version_id uuid, p_project_vessel_ids uuid[]) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_revision_attach(p_submission_id uuid, p_document_id uuid, p_revision_label text, p_core_version_id uuid, p_project_vessel_ids uuid[]) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_revision_detach(p_revision_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_revision_detach(p_revision_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_revision_detach(p_revision_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_revision_detach(p_revision_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_revision_set_vessels(p_revision_id uuid, p_project_vessel_ids uuid[], p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_revision_set_vessels(p_revision_id uuid, p_project_vessel_ids uuid[], p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_revision_set_vessels(p_revision_id uuid, p_project_vessel_ids uuid[], p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_revision_set_vessels(p_revision_id uuid, p_project_vessel_ids uuid[], p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_revision_withdraw(p_revision_id uuid, p_expected_row_version integer, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_revision_withdraw(p_revision_id uuid, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_revision_withdraw(p_revision_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_revision_withdraw(p_revision_id uuid, p_expected_row_version integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_submission_acknowledge(p_submission_id uuid, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_submission_acknowledge(p_submission_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_submission_create(p_project_id uuid, p_transmittal_ref text, p_submitted_by_org_id uuid, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_submission_create(p_project_id uuid, p_transmittal_ref text, p_submitted_by_org_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_submission_create(p_project_id uuid, p_transmittal_ref text, p_submitted_by_org_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_submission_create(p_project_id uuid, p_transmittal_ref text, p_submitted_by_org_id uuid, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_submission_submit(p_submission_id uuid, p_expected_row_version integer, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_submission_submit(p_submission_id uuid, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_submission_submit(p_submission_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_submission_submit(p_submission_id uuid, p_expected_row_version integer, p_reason text) TO int_surveyor;

GRANT SELECT ON TABLE pa_document_revisions TO ext_user;

GRANT SELECT ON TABLE pa_document_revisions TO int_auditor;

GRANT SELECT ON TABLE pa_document_revisions TO int_compliance;

GRANT SELECT ON TABLE pa_document_revisions TO int_coordinator;

GRANT SELECT ON TABLE pa_document_revisions TO int_finance;

GRANT SELECT ON TABLE pa_document_revisions TO int_hr;

GRANT SELECT ON TABLE pa_document_revisions TO int_manager;

GRANT SELECT ON TABLE pa_document_revisions TO int_surveyor;

GRANT SELECT ON TABLE pa_document_revisions TO int_sysadmin;

GRANT SELECT ON TABLE pa_document_revisions TO int_training;

GRANT SELECT ON TABLE pa_document_revisions TO int_viewer;

GRANT SELECT ON TABLE pa_documents TO ext_user;

GRANT SELECT ON TABLE pa_documents TO int_auditor;

GRANT SELECT ON TABLE pa_documents TO int_compliance;

GRANT SELECT ON TABLE pa_documents TO int_coordinator;

GRANT SELECT ON TABLE pa_documents TO int_finance;

GRANT SELECT ON TABLE pa_documents TO int_hr;

GRANT SELECT ON TABLE pa_documents TO int_manager;

GRANT SELECT ON TABLE pa_documents TO int_surveyor;

GRANT SELECT ON TABLE pa_documents TO int_sysadmin;

GRANT SELECT ON TABLE pa_documents TO int_training;

GRANT SELECT ON TABLE pa_documents TO int_viewer;

GRANT SELECT ON TABLE pa_project_jobs TO ext_user;

GRANT SELECT ON TABLE pa_project_jobs TO int_auditor;

GRANT SELECT ON TABLE pa_project_jobs TO int_compliance;

GRANT SELECT ON TABLE pa_project_jobs TO int_coordinator;

GRANT SELECT ON TABLE pa_project_jobs TO int_finance;

GRANT SELECT ON TABLE pa_project_jobs TO int_hr;

GRANT SELECT ON TABLE pa_project_jobs TO int_manager;

GRANT SELECT ON TABLE pa_project_jobs TO int_surveyor;

GRANT SELECT ON TABLE pa_project_jobs TO int_sysadmin;

GRANT SELECT ON TABLE pa_project_jobs TO int_training;

GRANT SELECT ON TABLE pa_project_jobs TO int_viewer;

GRANT SELECT ON TABLE pa_submissions TO ext_user;

GRANT SELECT ON TABLE pa_submissions TO int_auditor;

GRANT SELECT ON TABLE pa_submissions TO int_compliance;

GRANT SELECT ON TABLE pa_submissions TO int_coordinator;

GRANT SELECT ON TABLE pa_submissions TO int_finance;

GRANT SELECT ON TABLE pa_submissions TO int_hr;

GRANT SELECT ON TABLE pa_submissions TO int_manager;

GRANT SELECT ON TABLE pa_submissions TO int_surveyor;

GRANT SELECT ON TABLE pa_submissions TO int_sysadmin;

GRANT SELECT ON TABLE pa_submissions TO int_training;

GRANT SELECT ON TABLE pa_submissions TO int_viewer;

GRANT SELECT ON TABLE staff_pa_qualifications TO int_auditor;

GRANT SELECT ON TABLE staff_pa_qualifications TO int_compliance;

GRANT SELECT ON TABLE staff_pa_qualifications TO int_coordinator;

GRANT SELECT ON TABLE staff_pa_qualifications TO int_finance;

GRANT SELECT ON TABLE staff_pa_qualifications TO int_hr;

GRANT SELECT ON TABLE staff_pa_qualifications TO int_manager;

GRANT SELECT ON TABLE staff_pa_qualifications TO int_surveyor;

GRANT SELECT ON TABLE staff_pa_qualifications TO int_sysadmin;

GRANT SELECT ON TABLE staff_pa_qualifications TO int_training;

GRANT SELECT ON TABLE staff_pa_qualifications TO int_viewer;

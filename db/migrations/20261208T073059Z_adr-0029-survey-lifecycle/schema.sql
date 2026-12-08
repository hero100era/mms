-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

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
       and sq.valid @> now()
  );
$$;

REVOKE EXECUTE ON FUNCTION job_participant_sod_check() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_reviewer_sod_check() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION normalize_additional_emails(p_emails text[]) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION resolve_job_handling_unit(p_job_type text, p_office_unit_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION resolve_survey_request_office(p_request_kind text, p_ship_id uuid, p_org_id uuid, p_office_unit_id uuid, p_port_code text, p_port_name text, p_role text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION user_active_grade(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION user_has_active_qualification(p_user_id uuid, p_action_code text) FROM PUBLIC;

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
                    and r.org_id = any (private.my_org_ids())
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
                      j.org_id = any (private.my_org_ids())
                      or exists (
                        select 1 from fleet.ship_party sp
                        where sp.ship_id = j.ship_id
                          and sp.org_id = any (private.my_org_ids())
                          and sp.valid @> now()
                      )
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
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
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

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

ALTER TABLE upload DROP CONSTRAINT upload_entity_type_ck;

ALTER TABLE core.upload
ADD CONSTRAINT upload_entity_type_ck CHECK (entity_type IN ('survey_request'::text, 'survey_job'::text)) NOT VALID;

ALTER TABLE core.upload VALIDATE CONSTRAINT upload_entity_type_ck;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

ALTER TABLE finding_comment ADD COLUMN regulatory_reference text;

ALTER TABLE finding_comment
ADD COLUMN severity text CONSTRAINT finding_comment_severity_ck CHECK (severity IS NULL OR (severity IN ('detainable'::text, 'major_non_conformity'::text, 'action_required_prior_to_departure'::text, 'rectify_within_14_days'::text, 'rectify_within_30_days'::text, 'next_scheduled_survey'::text)));

ALTER TABLE finding_comment
ADD COLUMN raised_by uuid CONSTRAINT finding_comment_raised_by_fk REFERENCES iam.app_user (id);

ALTER TABLE finding_comment
ADD COLUMN closed_by uuid CONSTRAINT finding_comment_closed_by_fk REFERENCES iam.app_user (id);

ALTER TABLE finding_comment ADD COLUMN closed_at timestamptz;

ALTER TABLE finding_comment ADD COLUMN closing_job_id uuid;

ALTER TABLE finding_comment
ADD COLUMN flag_concurrence_doc_id uuid CONSTRAINT finding_comment_flag_doc_fk REFERENCES core.document (id) ON DELETE SET NULL;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER TABLE job ADD COLUMN reviewed_at timestamptz;
ALTER TABLE job ADD COLUMN review_notes text;
ALTER TABLE job ADD COLUMN staged_payload jsonb;

ALTER TABLE job
ADD COLUMN handling_unit_id uuid CONSTRAINT job_handling_unit_fk REFERENCES core.org_unit (id);

ALTER TABLE job
ADD COLUMN review_status text CONSTRAINT job_review_status_ck CHECK (review_status IS NULL OR (review_status IN ('pending'::text, 'approved'::text, 'revision_requested'::text)));

ALTER TABLE job
ADD COLUMN reviewed_by uuid CONSTRAINT job_reviewed_by_fk REFERENCES iam.app_user (id);





CREATE TABLE IF NOT EXISTS attendance_record (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    user_id uuid NOT NULL,
    attended_from timestamptz NOT NULL,
    attended_to timestamptz NOT NULL,
    attendance_mode text NOT NULL,
    port_code text,
    location_detail text,
    boarding_evidence_doc_id uuid,
    notes text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT attendance_record_pk PRIMARY KEY (id),
    CONSTRAINT attendance_record_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE CASCADE,
    CONSTRAINT attendance_record_dates_ck CHECK (attended_to >= attended_from),
    CONSTRAINT attendance_record_mode_ck CHECK (attendance_mode IN ('onboard_afloat'::text, 'drydock'::text, 'in_water'::text, 'yard_site'::text, 'factory'::text, 'remote'::text))
);

CREATE INDEX IF NOT EXISTS attendance_record_job_ix ON attendance_record (job_id);

CREATE INDEX IF NOT EXISTS attendance_record_user_ix ON attendance_record (user_id);

ALTER TABLE attendance_record ENABLE ROW LEVEL SECURITY;

CREATE POLICY attendance_record_staff_read ON attendance_record FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (EXISTS ( SELECT 1 FROM job j WHERE ((j.id = attendance_record.job_id) AND ((j.office_unit_id = ANY (private.my_handling_offices())) OR ((j.handling_unit_id IS NOT NULL) AND (j.handling_unit_id = ANY (private.my_handling_offices())))))));

CREATE TABLE IF NOT EXISTS billing_milestone (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    fee_type text NOT NULL,
    description text,
    amount numeric(12,2) NOT NULL,
    currency character(3) DEFAULT 'USD' NOT NULL,
    billed_status text DEFAULT 'unbilled' NOT NULL,
    invoiced_at timestamptz,
    paid_at timestamptz,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT billing_milestone_pk PRIMARY KEY (id),
    CONSTRAINT billing_milestone_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE CASCADE,
    CONSTRAINT billing_milestone_amount_ck CHECK (amount >= 0::numeric),
    CONSTRAINT billing_milestone_fee_type_ck CHECK (fee_type IN ('intake_fee'::text, 'attendance_hourly'::text, 'statutory_certificate_fee'::text, 'plan_appraisal_fee'::text, 'manual_support_fee'::text, 'travel_disbursement'::text)),
    CONSTRAINT billing_milestone_status_ck CHECK (billed_status IN ('unbilled'::text, 'invoiced'::text, 'paid'::text, 'waived'::text))
);

CREATE INDEX IF NOT EXISTS billing_milestone_job_ix ON billing_milestone (job_id);

ALTER TABLE billing_milestone ENABLE ROW LEVEL SECURITY;

CREATE POLICY billing_milestone_staff_read ON billing_milestone FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (EXISTS ( SELECT 1 FROM job j WHERE ((j.id = billing_milestone.job_id) AND ((j.office_unit_id = ANY (private.my_handling_offices())) OR ((j.handling_unit_id IS NOT NULL) AND (j.handling_unit_id = ANY (private.my_handling_offices())))))));

CREATE TABLE IF NOT EXISTS job_review (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    round_no integer NOT NULL,
    reviewer_user_id uuid NOT NULL,
    decision text NOT NULL,
    reason text NOT NULL,
    notes text,
    reviewed_at timestamptz DEFAULT now() NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT job_review_pk PRIMARY KEY (id),
    CONSTRAINT job_review_round_uk UNIQUE (job_id, round_no),
    CONSTRAINT job_review_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE CASCADE,
    CONSTRAINT job_review_decision_ck CHECK (decision IN ('approve'::text, 'request_revision'::text)),
    CONSTRAINT job_review_round_ck CHECK (round_no >= 1)
);

CREATE INDEX IF NOT EXISTS job_review_job_ix ON job_review (job_id);

CREATE INDEX IF NOT EXISTS job_review_reviewer_ix ON job_review (reviewer_user_id);

ALTER TABLE job_review ENABLE ROW LEVEL SECURITY;

CREATE POLICY job_review_staff_read ON job_review FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (EXISTS ( SELECT 1 FROM job j WHERE ((j.id = job_review.job_id) AND ((j.office_unit_id = ANY (private.my_handling_offices())) OR ((j.handling_unit_id IS NOT NULL) AND (j.handling_unit_id = ANY (private.my_handling_offices())))))));

ALTER TABLE attendance_record
ADD CONSTRAINT attendance_record_doc_fk FOREIGN KEY (boarding_evidence_doc_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE attendance_record
ADD CONSTRAINT attendance_record_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

ALTER TABLE job_review
ADD CONSTRAINT job_review_reviewer_fk FOREIGN KEY (reviewer_user_id) REFERENCES iam.app_user (id);

CREATE OR REPLACE TRIGGER attendance_record_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON attendance_record
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER attendance_record_stamp
    BEFORE INSERT OR UPDATE ON attendance_record
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER billing_milestone_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON billing_milestone
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER billing_milestone_stamp
    BEFORE INSERT OR UPDATE ON billing_milestone
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER job_review_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON job_review
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER job_review_stamp
    BEFORE INSERT OR UPDATE ON job_review
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

ALTER TABLE finding_line ADD COLUMN regulatory_reference text;

ALTER TABLE finding_line
ADD COLUMN severity text CONSTRAINT finding_line_severity_ck CHECK (severity IS NULL OR (severity IN ('detainable'::text, 'major_non_conformity'::text, 'action_required_prior_to_departure'::text, 'rectify_within_14_days'::text, 'rectify_within_30_days'::text, 'next_scheduled_survey'::text)));

ALTER TABLE finding_line
ADD COLUMN raised_by uuid CONSTRAINT finding_line_raised_by_fk REFERENCES iam.app_user (id);

ALTER TABLE finding_line
ADD COLUMN closed_by uuid CONSTRAINT finding_line_closed_by_fk REFERENCES iam.app_user (id);

ALTER TABLE finding_line
ADD COLUMN flag_concurrence_doc_id uuid CONSTRAINT finding_line_flag_doc_fk REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE job DROP CONSTRAINT job_type_ck;

ALTER TABLE survey.job
ADD CONSTRAINT job_type_ck CHECK (job_type IN ('survey'::text, 'audit'::text, 'mc_testing'::text, 'newbuilding'::text, 'pac'::text, 'manual_support'::text)) NOT VALID;

ALTER TABLE survey.job VALIDATE CONSTRAINT job_type_ck;

CREATE OR REPLACE TRIGGER job_reviewer_sod_check
    BEFORE INSERT OR UPDATE OF reviewer_user_id ON job
    FOR EACH ROW
    EXECUTE FUNCTION private.job_reviewer_sod_check();

ALTER POLICY job_staff_read ON job USING ((office_unit_id = ANY (private.my_handling_offices())) OR ((handling_unit_id IS NOT NULL) AND (handling_unit_id = ANY (private.my_handling_offices()))));



CREATE OR REPLACE TRIGGER job_participant_sod_check
    BEFORE INSERT OR UPDATE OF user_id ON job_participant
    FOR EACH ROW
    EXECUTE FUNCTION private.job_participant_sod_check();

ALTER TABLE survey_request DROP CONSTRAINT survey_request_status_ck;

ALTER TABLE survey.survey_request
ADD CONSTRAINT survey_request_status_ck CHECK (status IN ('draft'::text, 'submitted'::text, 'accepted'::text, 'clarification_requested'::text, 'rejected'::text, 'cancelled'::text)) NOT VALID;

ALTER TABLE survey.survey_request VALIDATE CONSTRAINT survey_request_status_ck;

GRANT SELECT ON TABLE attendance_record TO int_auditor;

GRANT SELECT ON TABLE attendance_record TO int_compliance;

GRANT SELECT ON TABLE attendance_record TO int_coordinator;

GRANT SELECT ON TABLE attendance_record TO int_finance;

GRANT SELECT ON TABLE attendance_record TO int_hr;

GRANT SELECT ON TABLE attendance_record TO int_manager;

GRANT SELECT ON TABLE attendance_record TO int_surveyor;

GRANT SELECT ON TABLE attendance_record TO int_sysadmin;

GRANT SELECT ON TABLE attendance_record TO int_viewer;

GRANT SELECT ON TABLE billing_milestone TO int_auditor;

GRANT SELECT ON TABLE billing_milestone TO int_compliance;

GRANT SELECT ON TABLE billing_milestone TO int_coordinator;

GRANT SELECT ON TABLE billing_milestone TO int_finance;

GRANT SELECT ON TABLE billing_milestone TO int_hr;

GRANT SELECT ON TABLE billing_milestone TO int_manager;

GRANT SELECT ON TABLE billing_milestone TO int_surveyor;

GRANT SELECT ON TABLE billing_milestone TO int_sysadmin;

GRANT SELECT ON TABLE billing_milestone TO int_viewer;

GRANT SELECT ON TABLE job_review TO int_auditor;

GRANT SELECT ON TABLE job_review TO int_compliance;

GRANT SELECT ON TABLE job_review TO int_coordinator;

GRANT SELECT ON TABLE job_review TO int_finance;

GRANT SELECT ON TABLE job_review TO int_hr;

GRANT SELECT ON TABLE job_review TO int_manager;

GRANT SELECT ON TABLE job_review TO int_surveyor;

GRANT SELECT ON TABLE job_review TO int_sysadmin;

GRANT SELECT ON TABLE job_review TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION finding_comment_close(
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
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_closing_job_id is null then
    raise exception 'closing_job_required' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.deficiency.close');
  perform private.assert_authority('survey.deficiency.close');

  select * into v_fc from fleet.finding_comment where id = p_finding_id for update;
  if not found then
    raise exception 'finding_comment_not_found' using errcode = 'P0002';
  end if;
  if v_fc.status in ('C', 'X') then
    raise exception 'invalid_state_transition: finding already closed or voided' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_closing_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.job_type = 'manual_support' then
    if v_job.job_status not in ('approved', 'completed')
       or v_job.reviewer_user_id is null
       or v_job.reviewer_user_id = v_job.lead_user_id then
      raise exception 'approved_manual_support_job_required' using errcode = '42501';
    end if;
    if not exists (
      select 1
        from core.document d
        join core.document_version dv on dv.document_id = d.id
       where d.entity_type = 'survey_job'
         and d.entity_id = p_closing_job_id
         and dv.scan_status = 'clean'
    ) then
      raise exception 'clean_supporting_document_required' using errcode = '22023';
    end if;
  elsif v_job.job_type not in ('survey', 'audit', 'mc_testing', 'newbuilding') then
    raise exception 'invalid_closing_job_type' using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason, v_fc.org_id);

  update fleet.finding_comment
     set status = 'C',
         closed_by = private.uid(),
         closed_at = now(),
         closing_job_id = p_closing_job_id,
         is_active = false,
         updated_by = private.uid()
   where id = p_finding_id;

  perform private.emit_event(
    'fleet.finding.closed', 'success', 'finding_comment', p_finding_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('closing_job_id', p_closing_job_id, 'evidence_doc_id', p_evidence_doc_id)
  );
  return p_finding_id;
end;
$$;

CREATE OR REPLACE FUNCTION finding_comment_postpone(
    p_finding_id uuid,
    p_new_due_date date,
    p_reason text,
    p_risk_mitigation text,
    p_flag_concurrence_doc_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_fc fleet.finding_comment;
  v_is_statutory boolean;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_risk_mitigation is null or btrim(p_risk_mitigation) = '' then
    raise exception 'risk_mitigation_required' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.deficiency.postpone');
  perform private.assert_authority('survey.deficiency.postpone');

  select * into v_fc from fleet.finding_comment where id = p_finding_id for update;
  if not found then
    raise exception 'finding_comment_not_found' using errcode = 'P0002';
  end if;
  if v_fc.status in ('C', 'X') then
    raise exception 'invalid_state_transition: cannot postpone closed or voided finding' using errcode = '22023';
  end if;

  v_is_statutory := (
    v_fc.finding_type in ('S', 'SD', 'ST', 'MN')
    or v_fc.severity in ('detainable', 'major_non_conformity')
  );
  if v_is_statutory and p_flag_concurrence_doc_id is null then
    raise exception 'flag_concurrence_document_required' using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason, v_fc.org_id);

  update fleet.finding_comment
     set status = 'P',
         postponed_due_date = p_new_due_date,
         flag_concurrence_doc_id = coalesce(p_flag_concurrence_doc_id, flag_concurrence_doc_id),
         updated_by = private.uid()
   where id = p_finding_id;

  perform private.emit_event(
    'fleet.finding.postponed', 'success', 'finding_comment', p_finding_id, null, p_reason,
    jsonb_build_object(
      'previous_due_date', v_fc.due_date,
      'postponed_due_date', p_new_due_date,
      'risk_mitigation', p_risk_mitigation,
      'flag_concurrence_doc_id', p_flag_concurrence_doc_id
    )
  );
  return p_finding_id;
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

  -- Grade >= 3 reviewer required for Grade-1 junior leads
  v_lead_grade := private.user_active_grade(p_lead_user_id);
  v_reviewer_grade := private.user_active_grade(p_reviewer_user_id);
  if v_lead_grade is not null and v_lead_grade <= 1 and coalesce(v_reviewer_grade, 0) < 3 then
    raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
  end if;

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

CREATE OR REPLACE FUNCTION job_attendance_add(
    p_job_id uuid,
    p_attended_from timestamptz,
    p_attended_to timestamptz,
    p_attendance_mode text,
    p_port_code text DEFAULT NULL,
    p_location_detail text DEFAULT NULL,
    p_boarding_evidence_doc_id uuid DEFAULT NULL,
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
  v_id uuid;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.job_type not in ('survey', 'audit', 'mc_testing', 'newbuilding') then
    raise exception 'attendance_not_applicable_for_job_type' using errcode = '22023';
  end if;
  if p_attended_to < p_attended_from then
    raise exception 'invalid_dates: attended_to must be >= attended_from' using errcode = '22023';
  end if;
  if private.active_role() in ('ext_user', 'int_viewer', 'int_compliance') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_in_scope(v_job.office_unit_id);

  insert into survey.attendance_record (
    job_id, user_id, attended_from, attended_to, attendance_mode,
    port_code, location_detail, boarding_evidence_doc_id, notes, created_by
  ) values (
    p_job_id, private.uid(), p_attended_from, p_attended_to, p_attendance_mode,
    p_port_code, p_location_detail, p_boarding_evidence_doc_id, p_notes, private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'survey.attendance.recorded', 'success', 'survey_job', p_job_id, v_job.office_unit_id, p_notes,
    jsonb_build_object('attendance_id', v_id, 'attendance_mode', p_attendance_mode, 'port_code', p_port_code)
  );
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_billing_milestone_add(
    p_job_id uuid,
    p_fee_type text,
    p_amount numeric,
    p_currency character DEFAULT 'USD',
    p_description text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_id uuid;
  v_total numeric(12, 2);
begin
  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if private.active_role() not in ('int_coordinator', 'int_manager', 'int_finance', 'int_surveyor', 'int_auditor') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  if private.active_role() <> 'int_finance' then
    perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
  end if;

  insert into survey.billing_milestone (
    job_id, fee_type, description, amount, currency, billed_status, created_by
  ) values (
    p_job_id, p_fee_type, p_description, p_amount, upper(p_currency), 'unbilled', private.uid()
  ) returning id into v_id;

  select coalesce(sum(amount), 0) into v_total
    from survey.billing_milestone
   where job_id = p_job_id
     and billed_status <> 'waived';

  update survey.job
     set fee = least(v_total, 9999999.99),
         updated_by = private.uid()
   where id = p_job_id;

  perform private.emit_event(
    'survey.billing_milestone.created', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_description,
    jsonb_build_object('milestone_id', v_id, 'fee_type', p_fee_type, 'amount', p_amount, 'currency', upper(p_currency))
  );
  return v_id;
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
  if p_job_type not in ('survey', 'audit', 'mc_testing', 'newbuilding', 'pac', 'manual_support') then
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
        'ship_status_change', 'finding_issue', 'finding_update', 'finding_close', 'finding_delete'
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

CREATE OR REPLACE FUNCTION job_detail(
    p_job_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
declare
  v_job jsonb;
  v_participants jsonb;
  v_survey_lines jsonb;
  v_finding_lines jsonb;
  v_reviews jsonb;
  v_attendance jsonb;
  v_billing jsonb;
  v_children jsonb;
  v_docs jsonb;
  v_versions jsonb;
  v_audit jsonb;
begin
  select to_jsonb(j) into v_job
    from api.jobs j
   where j.id = p_job_id;

  if v_job is null then
    return null;
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', jp.id,
        'user_id', jp.user_id,
        'display_name', u.display_name,
        'is_monitor', jp.is_monitor,
        'is_trainee', jp.is_trainee
      )
      order by jp.created_at asc
    ),
    '[]'::jsonb
  ) into v_participants
    from survey.job_participant jp
    left join iam.app_user u on u.id = jp.user_id
   where jp.job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(sl) order by sl.created_at asc), '[]'::jsonb) into v_survey_lines
    from survey.survey_line sl
   where sl.job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(fl) order by fl.created_at asc), '[]'::jsonb) into v_finding_lines
    from survey.finding_line fl
   where fl.job_id = p_job_id;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', jr.id,
        'round_no', jr.round_no,
        'reviewer_user_id', jr.reviewer_user_id,
        'reviewer_name', u.display_name,
        'decision', jr.decision,
        'reason', jr.reason,
        'notes', jr.notes,
        'reviewed_at', jr.reviewed_at
      )
      order by jr.round_no desc
    ),
    '[]'::jsonb
  ) into v_reviews
    from survey.job_review jr
    left join iam.app_user u on u.id = jr.reviewer_user_id
   where jr.job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(ar) order by ar.attended_from desc), '[]'::jsonb) into v_attendance
    from survey.attendance_record ar
   where ar.job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(bm) order by bm.created_at asc), '[]'::jsonb) into v_billing
    from survey.billing_milestone bm
   where bm.job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(cj) order by cj.created_at asc), '[]'::jsonb) into v_children
    from api.jobs cj
   where cj.parent_job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(d)), '[]'::jsonb) into v_docs
    from api.documents d
   where d.entity_type = 'survey_job'
     and d.entity_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(v) order by v.revision_no desc), '[]'::jsonb) into v_versions
    from api.document_versions v
   where v.document_id in (
     select d.id
       from api.documents d
      where d.entity_type = 'survey_job'
        and d.entity_id = p_job_id
   );

  select coalesce(jsonb_agg(to_jsonb(e) order by e.occurred_at desc), '[]'::jsonb) into v_audit
    from api.audit_events e
   where e.subject_id = p_job_id;

  return jsonb_build_object(
    'job', v_job,
    'participants', v_participants,
    'surveyLines', v_survey_lines,
    'findingLines', v_finding_lines,
    'reviews', v_reviews,
    'attendanceRecords', v_attendance,
    'billingMilestones', v_billing,
    'childJobs', v_children,
    'documents', v_docs,
    'versions', v_versions,
    'auditEvents', v_audit
  );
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

  if v_job.reviewer_user_id is not null and p_new_lead_user_id = v_job.reviewer_user_id then
    raise exception 'lead_cannot_be_reviewer' using errcode = '42501';
  end if;

  v_lead_grade := private.user_active_grade(p_new_lead_user_id);
  v_reviewer_grade := case when v_job.reviewer_user_id is not null then private.user_active_grade(v_job.reviewer_user_id) else null end;
  if v_lead_grade is not null and v_lead_grade <= 1 and coalesce(v_reviewer_grade, 0) < 3 then
    raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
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

  if v_job.lead_user_id is not null and p_new_reviewer_user_id = v_job.lead_user_id then
    raise exception 'lead_cannot_be_reviewer' using errcode = '42501';
  end if;

  v_lead_grade := case when v_job.lead_user_id is not null then private.user_active_grade(v_job.lead_user_id) else null end;
  v_reviewer_grade := private.user_active_grade(p_new_reviewer_user_id);
  if v_lead_grade is not null and v_lead_grade <= 1 and coalesce(v_reviewer_grade, 0) < 3 then
    raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
  end if;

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

  -- Re-verify reviewer grade at sign-off for Grade-1 junior leads
  v_lead_grade := private.user_active_grade(v_job.lead_user_id);
  v_reviewer_grade := private.user_active_grade(private.uid());
  if v_lead_grade is not null and v_lead_grade <= 1 and coalesce(v_reviewer_grade, 0) < 3 then
    raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
  end if;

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
        join core.document_version dv on dv.document_id = d.id
       where d.entity_type = 'survey_job'
         and d.entity_id = p_job_id
         and dv.scan_status = 'clean'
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
      select status into v_old_ship_status from fleet.ship where id = v_target_id for update;
      if not found then
        raise exception 'ship_not_found' using errcode = 'P0002';
      end if;
      update fleet.ship
         set status = v_new_status,
             updated_by = private.uid()
       where id = v_target_id;
      perform private.emit_event(
        'fleet.ship.status_changed', 'success', 'ship', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('previous_status', v_old_ship_status, 'new_status', v_new_status, 'manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_issue' then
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

    perform private.emit_event(
      'survey.job.review_approved', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('round_no', v_round_no, 'notes', p_notes)
    );
  end if;

  return p_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_start(
    p_job_id uuid,
    p_expected_row_version integer,
    p_reason text DEFAULT 'Job execution started'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_changed int;
begin
  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status <> 'assigned' then
    raise exception 'invalid_state_transition: job must be assigned to start' using errcode = '22023';
  end if;
  if v_job.lead_user_id is null or v_job.reviewer_user_id is null then
    raise exception 'lead_and_reviewer_required' using errcode = '22023';
  end if;
  if private.uid() <> v_job.lead_user_id and private.active_role() not in ('int_manager', 'int_coordinator') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Job execution started'), v_job.org_id);
  update survey.job
     set job_status = 'executing',
         updated_by = private.uid()
   where id = p_job_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  return p_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_submit_for_review(
    p_job_id uuid,
    p_expected_row_version integer,
    p_reason text,
    p_staged_payload jsonb DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_payload jsonb;
  v_action_kind text;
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
  if v_job.job_status not in ('assigned', 'executing') then
    raise exception 'invalid_state_transition: job must be assigned or executing' using errcode = '22023';
  end if;
  if v_job.reviewer_user_id is null or v_job.lead_user_id is null then
    raise exception 'lead_and_reviewer_required' using errcode = '22023';
  end if;
  if private.uid() <> v_job.lead_user_id and private.active_role() <> 'int_manager' then
    raise exception 'insufficient_privilege: only lead or manager can submit for review' using errcode = '42501';
  end if;

  v_payload := coalesce(p_staged_payload, v_job.staged_payload);

  if v_job.job_type = 'manual_support' then
    perform private.assert_not_break_glass('manual_support.execute');
    if private.active_role() = 'int_sysadmin' then
      raise exception 'insufficient_privilege: sysadmin cannot execute manual_support' using errcode = '42501';
    end if;
    if v_payload is null then
      raise exception 'staged_payload_required' using errcode = '22023';
    end if;
    v_action_kind := v_payload ->> 'action_kind';
    if v_action_kind is null or v_action_kind not in (
      'ship_status_change', 'finding_issue', 'finding_update', 'finding_close', 'finding_delete'
    ) then
      raise exception 'invalid_manual_support_action_kind' using errcode = '22023';
    end if;
    -- Clean supporting document gate (ADR-0029 §2)
    if not exists (
      select 1
        from core.document d
        join core.document_version dv on dv.document_id = d.id
       where d.entity_type = 'survey_job'
         and d.entity_id = p_job_id
         and dv.scan_status = 'clean'
    ) then
      raise exception 'clean_supporting_document_required' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  update survey.job
     set job_status = 'pending_review',
         review_status = 'pending',
         staged_payload = v_payload,
         updated_by = private.uid()
   where id = p_job_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.job.submitted_for_review', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('job_type', v_job.job_type, 'reviewer_user_id', v_job.reviewer_user_id)
  );
  return p_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION survey_request_cancel(
    p_id uuid,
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
        select 1 from fleet.ship_party
         where ship_id = v_req.ship_id
           and org_id = v_req.org_id
           and valid @> now()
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

CREATE OR REPLACE FUNCTION survey_request_recall(
    p_id uuid,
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
      select 1 from fleet.ship_party
       where ship_id = v_req.ship_id
         and org_id = v_req.org_id
         and valid @> now()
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

CREATE OR REPLACE FUNCTION survey_request_update(
    p_id uuid,
    p_expected_row_version integer,
    p_port_name text DEFAULT NULL,
    p_port_country text DEFAULT NULL,
    p_port_code text DEFAULT NULL,
    p_estimated_arrival timestamptz DEFAULT NULL,
    p_estimated_departure timestamptz DEFAULT NULL,
    p_survey_types text[] DEFAULT NULL,
    p_scope_description text DEFAULT NULL,
    p_agent_contact jsonb DEFAULT NULL,
    p_additional_emails text[] DEFAULT NULL,
    p_office_unit_id uuid DEFAULT NULL,
    p_reason text DEFAULT NULL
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
      select 1 from fleet.ship_party
       where ship_id = v_req.ship_id
         and org_id = v_req.org_id
         and valid @> now()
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

CREATE OR REPLACE VIEW jobs WITH (security_invoker=true) AS
 SELECT j.id,
    j.job_type,
    j.parent_job_id,
    j.survey_request_id,
    sr.request_no AS survey_request_no,
    j.ship_id,
    s.name AS ship_name,
    s.imo_number AS ship_imo_number,
    j.org_id,
    o.name AS org_name,
    j.office_unit_id,
    private.org_unit_name(j.office_unit_id) AS office_unit_name,
    j.handling_unit_id,
        CASE
            WHEN j.handling_unit_id IS NOT NULL THEN private.org_unit_name(j.handling_unit_id)
            ELSE NULL::text
        END AS handling_unit_name,
    j.lead_user_id,
    lu.display_name AS lead_user_name,
    j.reviewer_user_id,
    ru.display_name AS reviewer_user_name,
    j.job_status,
    j.review_status,
    j.reviewed_by,
    j.reviewed_at,
    j.review_notes,
    j.staged_payload,
    j.description,
    j.location,
    j.fee,
    j.comments,
    j.additional,
    j.is_active,
    j.created_at,
    j.created_by,
    j.updated_at,
    j.updated_by,
    j.row_version
   FROM survey.job j
     LEFT JOIN survey.survey_request sr ON sr.id = j.survey_request_id
     LEFT JOIN fleet.ship s ON s.id = j.ship_id
     LEFT JOIN party.organization o ON o.id = j.org_id
     LEFT JOIN iam.app_user lu ON lu.id = j.lead_user_id
     LEFT JOIN iam.app_user ru ON ru.id = j.reviewer_user_id;

REVOKE EXECUTE ON FUNCTION finding_comment_close(p_finding_id uuid, p_closing_job_id uuid, p_reason text, p_evidence_doc_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION finding_comment_postpone(p_finding_id uuid, p_new_due_date date, p_reason text, p_risk_mitigation text, p_flag_concurrence_doc_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_assign(p_job_id uuid, p_expected_row_version integer, p_lead_user_id uuid, p_reviewer_user_id uuid, p_participant_ids uuid[], p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_attendance_add(p_job_id uuid, p_attended_from timestamp with time zone, p_attended_to timestamp with time zone, p_attendance_mode text, p_port_code text, p_location_detail text, p_boarding_evidence_doc_id uuid, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_billing_milestone_add(p_job_id uuid, p_fee_type text, p_amount numeric, p_currency character, p_description text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_create(p_job_type text, p_office_unit_id uuid, p_ship_id uuid, p_org_id uuid, p_parent_job_id uuid, p_handling_unit_id uuid, p_description text, p_location text, p_staged_payload jsonb, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_detail(p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_reassign_lead(p_job_id uuid, p_expected_row_version integer, p_new_lead_user_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_reassign_reviewer(p_job_id uuid, p_expected_row_version integer, p_new_reviewer_user_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_review_submit(p_job_id uuid, p_expected_row_version integer, p_decision text, p_reason text, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_start(p_job_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_submit_for_review(p_job_id uuid, p_expected_row_version integer, p_reason text, p_staged_payload jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_request_cancel(p_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_request_recall(p_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_request_update(p_id uuid, p_expected_row_version integer, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_additional_emails text[], p_office_unit_id uuid, p_reason text) FROM PUBLIC;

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
    r.additional_emails,
    r.row_version
   FROM survey.survey_request r
     LEFT JOIN fleet.ship s ON s.id = r.ship_id
     JOIN party.organization o ON o.id = r.org_id;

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
    case when v_doc.entity_type = 'survey_request' then v_req.office_unit_id when v_doc.entity_type = 'survey_job' then coalesce(v_job.handling_unit_id, v_job.office_unit_id) else null end,
    null,
    jsonb_build_object(
      'document_id', v_version.document_id,
      'storage_path', p_storage_path
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION survey_request_accept(
    p_id uuid,
    p_reason text,
    p_triage_notes text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_req survey.survey_request;
  v_job_id uuid;
  v_has_survey boolean := false;
  v_has_audit boolean := false;
begin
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

      insert into survey.survey_line (job_id, survey_catalog_id, description, created_by)
      select v_job_id, cat.id, left(coalesce(cat.name, st.code), 120), private.uid()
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

      insert into survey.survey_line (job_id, survey_catalog_id, description, created_by)
      select v_job_id, cat.id, left(coalesce(cat.name, st.code), 120), private.uid()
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
end;
$$;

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

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION survey_request_detail(
    p_request_id uuid,
    p_include_stations boolean DEFAULT false,
    p_include_audit boolean DEFAULT true
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
declare
  v_request jsonb;
  v_docs jsonb;
  v_versions jsonb;
  v_audit jsonb;
  v_stations jsonb;
  v_jobs jsonb;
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
        'reviewer_user_id', j.reviewer_user_id,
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

  return jsonb_build_object(
    'request', v_request,
    'documents', v_docs,
    'versions', v_versions,
    'auditEvents', v_audit,
    'stations', v_stations,
    'jobs', v_jobs
  );
end;
$$;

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

GRANT EXECUTE ON FUNCTION finding_comment_close(p_finding_id uuid, p_closing_job_id uuid, p_reason text, p_evidence_doc_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION finding_comment_close(p_finding_id uuid, p_closing_job_id uuid, p_reason text, p_evidence_doc_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION finding_comment_close(p_finding_id uuid, p_closing_job_id uuid, p_reason text, p_evidence_doc_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION finding_comment_postpone(p_finding_id uuid, p_new_due_date date, p_reason text, p_risk_mitigation text, p_flag_concurrence_doc_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION finding_comment_postpone(p_finding_id uuid, p_new_due_date date, p_reason text, p_risk_mitigation text, p_flag_concurrence_doc_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION finding_comment_postpone(p_finding_id uuid, p_new_due_date date, p_reason text, p_risk_mitigation text, p_flag_concurrence_doc_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_assign(p_job_id uuid, p_expected_row_version integer, p_lead_user_id uuid, p_reviewer_user_id uuid, p_participant_ids uuid[], p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_assign(p_job_id uuid, p_expected_row_version integer, p_lead_user_id uuid, p_reviewer_user_id uuid, p_participant_ids uuid[], p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_attendance_add(p_job_id uuid, p_attended_from timestamp with time zone, p_attended_to timestamp with time zone, p_attendance_mode text, p_port_code text, p_location_detail text, p_boarding_evidence_doc_id uuid, p_notes text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_attendance_add(p_job_id uuid, p_attended_from timestamp with time zone, p_attended_to timestamp with time zone, p_attendance_mode text, p_port_code text, p_location_detail text, p_boarding_evidence_doc_id uuid, p_notes text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_attendance_add(p_job_id uuid, p_attended_from timestamp with time zone, p_attended_to timestamp with time zone, p_attendance_mode text, p_port_code text, p_location_detail text, p_boarding_evidence_doc_id uuid, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_attendance_add(p_job_id uuid, p_attended_from timestamp with time zone, p_attended_to timestamp with time zone, p_attendance_mode text, p_port_code text, p_location_detail text, p_boarding_evidence_doc_id uuid, p_notes text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_billing_milestone_add(p_job_id uuid, p_fee_type text, p_amount numeric, p_currency character, p_description text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_billing_milestone_add(p_job_id uuid, p_fee_type text, p_amount numeric, p_currency character, p_description text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_billing_milestone_add(p_job_id uuid, p_fee_type text, p_amount numeric, p_currency character, p_description text) TO int_finance;

GRANT EXECUTE ON FUNCTION job_billing_milestone_add(p_job_id uuid, p_fee_type text, p_amount numeric, p_currency character, p_description text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_billing_milestone_add(p_job_id uuid, p_fee_type text, p_amount numeric, p_currency character, p_description text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_create(p_job_type text, p_office_unit_id uuid, p_ship_id uuid, p_org_id uuid, p_parent_job_id uuid, p_handling_unit_id uuid, p_description text, p_location text, p_staged_payload jsonb, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_create(p_job_type text, p_office_unit_id uuid, p_ship_id uuid, p_org_id uuid, p_parent_job_id uuid, p_handling_unit_id uuid, p_description text, p_location text, p_staged_payload jsonb, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_create(p_job_type text, p_office_unit_id uuid, p_ship_id uuid, p_org_id uuid, p_parent_job_id uuid, p_handling_unit_id uuid, p_description text, p_location text, p_staged_payload jsonb, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_create(p_job_type text, p_office_unit_id uuid, p_ship_id uuid, p_org_id uuid, p_parent_job_id uuid, p_handling_unit_id uuid, p_description text, p_location text, p_staged_payload jsonb, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_create(p_job_type text, p_office_unit_id uuid, p_ship_id uuid, p_org_id uuid, p_parent_job_id uuid, p_handling_unit_id uuid, p_description text, p_location text, p_staged_payload jsonb, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION job_detail(p_job_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION job_detail(p_job_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_detail(p_job_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION job_detail(p_job_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_detail(p_job_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION job_detail(p_job_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION job_detail(p_job_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION job_detail(p_job_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_detail(p_job_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION job_detail(p_job_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION job_reassign_lead(p_job_id uuid, p_expected_row_version integer, p_new_lead_user_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_reassign_lead(p_job_id uuid, p_expected_row_version integer, p_new_lead_user_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_reassign_reviewer(p_job_id uuid, p_expected_row_version integer, p_new_reviewer_user_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_reassign_reviewer(p_job_id uuid, p_expected_row_version integer, p_new_reviewer_user_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_review_submit(p_job_id uuid, p_expected_row_version integer, p_decision text, p_reason text, p_notes text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_review_submit(p_job_id uuid, p_expected_row_version integer, p_decision text, p_reason text, p_notes text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_review_submit(p_job_id uuid, p_expected_row_version integer, p_decision text, p_reason text, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_review_submit(p_job_id uuid, p_expected_row_version integer, p_decision text, p_reason text, p_notes text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_start(p_job_id uuid, p_expected_row_version integer, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_start(p_job_id uuid, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_start(p_job_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_start(p_job_id uuid, p_expected_row_version integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_submit_for_review(p_job_id uuid, p_expected_row_version integer, p_reason text, p_staged_payload jsonb) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_submit_for_review(p_job_id uuid, p_expected_row_version integer, p_reason text, p_staged_payload jsonb) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_submit_for_review(p_job_id uuid, p_expected_row_version integer, p_reason text, p_staged_payload jsonb) TO int_manager;

GRANT EXECUTE ON FUNCTION job_submit_for_review(p_job_id uuid, p_expected_row_version integer, p_reason text, p_staged_payload jsonb) TO int_surveyor;

GRANT EXECUTE ON FUNCTION survey_request_cancel(p_id uuid, p_expected_row_version integer, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION survey_request_cancel(p_id uuid, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION survey_request_cancel(p_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION survey_request_cancel(p_id uuid, p_expected_row_version integer, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION survey_request_recall(p_id uuid, p_expected_row_version integer, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION survey_request_recall(p_id uuid, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION survey_request_recall(p_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION survey_request_recall(p_id uuid, p_expected_row_version integer, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION survey_request_update(p_id uuid, p_expected_row_version integer, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_additional_emails text[], p_office_unit_id uuid, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION survey_request_update(p_id uuid, p_expected_row_version integer, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_additional_emails text[], p_office_unit_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION survey_request_update(p_id uuid, p_expected_row_version integer, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_additional_emails text[], p_office_unit_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION survey_request_update(p_id uuid, p_expected_row_version integer, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_additional_emails text[], p_office_unit_id uuid, p_reason text) TO int_sysadmin;

GRANT SELECT ON TABLE jobs TO ext_user;

GRANT SELECT ON TABLE jobs TO int_auditor;

GRANT SELECT ON TABLE jobs TO int_compliance;

GRANT SELECT ON TABLE jobs TO int_coordinator;

GRANT SELECT ON TABLE jobs TO int_finance;

GRANT SELECT ON TABLE jobs TO int_hr;

GRANT SELECT ON TABLE jobs TO int_manager;

GRANT SELECT ON TABLE jobs TO int_surveyor;

GRANT SELECT ON TABLE jobs TO int_sysadmin;

GRANT SELECT ON TABLE jobs TO int_viewer;

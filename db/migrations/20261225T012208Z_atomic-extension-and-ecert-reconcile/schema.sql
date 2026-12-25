-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION ecert_committed_storage_keys(
    p_keys text[]
)
RETURNS TABLE(storage_key text)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;
  if p_keys is null or cardinality(p_keys) = 0 then
    return;
  end if;
  return query
  select distinct k.storage_key
    from (
      select c.issued_pdf_storage_key as storage_key
        from fleet.certificate c
       where c.issued_pdf_storage_key = any(p_keys)
      union all
      select cl.issued_pdf_storage_key as storage_key
        from survey.certificate_line cl
       where cl.issued_pdf_storage_key = any(p_keys)
    ) k
   where k.storage_key is not null;
end;
$$;

REVOKE EXECUTE ON FUNCTION ecert_committed_storage_keys(p_keys text[]) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION ecert_committed_storage_keys(p_keys text[]) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ecert_committed_storage_keys(p_keys text[]) TO worker;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION job_report_survey_extension_grant(
    p_survey_audit_id uuid,
    p_extension_until date,
    p_extension_basis text,
    p_authorisation_document_id uuid DEFAULT NULL,
    p_reason text DEFAULT NULL,
    p_force_majeure_override boolean DEFAULT false,
    p_expected_survey_audit_row_version integer DEFAULT NULL,
    p_mark_postponed boolean DEFAULT true,
    p_job_id uuid DEFAULT NULL,
    p_survey_line_id uuid DEFAULT NULL,
    p_expected_survey_line_row_version integer DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ext jsonb;
  v_sl survey.survey_line;
  v_job_id uuid := p_job_id;
  v_updated_line_id uuid := null;
  v_updated_line_version integer := null;
begin
  -- Delegate all extension role/authority/regulatory/scope/document checks
  -- to api.survey_extension_grant within the same transaction.
  v_ext := api.survey_extension_grant(
    p_survey_audit_id => p_survey_audit_id,
    p_extension_until => p_extension_until,
    p_extension_basis => p_extension_basis,
    p_authorisation_document_id => p_authorisation_document_id,
    p_reason => p_reason,
    p_force_majeure_override => p_force_majeure_override,
    p_expected_row_version => p_expected_survey_audit_row_version
  );

  if coalesce(p_mark_postponed, false) is true and p_survey_line_id is not null then
    if v_job_id is null then
      select sl.job_id into v_job_id
        from survey.survey_line sl
       where sl.id = p_survey_line_id;
      if not found then
        raise exception 'survey_line_not_found' using errcode = 'P0002';
      end if;
    end if;

    perform private.assert_job_scope_editable(v_job_id);

    select * into v_sl
      from survey.survey_line sl
     where sl.id = p_survey_line_id
       and sl.job_id = v_job_id
       for update;
    if not found then
      raise exception 'survey_line_not_found' using errcode = 'P0002';
    end if;
    if v_sl.posted_report_id is not null then
      raise exception 'survey_line_already_posted: released survey lines are immutable'
        using errcode = '22023';
    end if;
    if v_sl.onboard_locked_at is not null then
      raise exception 'survey_line_onboard_locked: onboard-approved survey lines cannot be updated'
        using errcode = '22023';
    end if;
    if p_expected_survey_line_row_version is null then
      raise exception 'expected_row_version_required: survey line update requires expected_row_version'
        using errcode = '22023';
    end if;
    if v_sl.row_version <> p_expected_survey_line_row_version then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;

    update survey.survey_line
       set survey_audit_id = coalesce(p_survey_audit_id, survey_audit_id),
           execution_status = 'postponed'::core.survey_execution_status_enum,
           postponement_date = p_extension_until,
           credit_periodical = false,
           updated_by = private.uid(),
           row_version = row_version + 1
     where id = p_survey_line_id
       and job_id = v_job_id
     returning id, row_version into v_updated_line_id, v_updated_line_version;
  end if;

  return v_ext || jsonb_build_object(
    'surveyLineId', v_updated_line_id,
    'surveyLineRowVersion', v_updated_line_version
  );
end;
$$;

REVOKE EXECUTE ON FUNCTION job_report_survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text, p_force_majeure_override boolean, p_expected_survey_audit_row_version integer, p_mark_postponed boolean, p_job_id uuid, p_survey_line_id uuid, p_expected_survey_line_row_version integer) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION job_report_survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text, p_force_majeure_override boolean, p_expected_survey_audit_row_version integer, p_mark_postponed boolean, p_job_id uuid, p_survey_line_id uuid, p_expected_survey_line_row_version integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION job_report_survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text, p_force_majeure_override boolean, p_expected_survey_audit_row_version integer, p_mark_postponed boolean, p_job_id uuid, p_survey_line_id uuid, p_expected_survey_line_row_version integer) TO int_manager;

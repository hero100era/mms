-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION job_update_description(
    p_job_id uuid,
    p_expected_row_version integer,
    p_description text,
    p_reason text DEFAULT 'Updated job description'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_role text;
  v_desc text := nullif(btrim(p_description), '');
  v_changed int;
begin
  v_role := private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager']);

  if v_desc is not null and char_length(v_desc) > 200 then
    raise exception 'description_too_long' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status in ('cancelled', 'rejected') then
    raise exception 'invalid_state_transition: cannot edit cancelled or rejected job' using errcode = '22023';
  end if;

  if v_role not in ('int_manager', 'int_coordinator')
     and private.uid() <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and private.uid() <> coalesce(v_job.reviewer_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and v_job.lead_user_id is not null
     and not exists (
       select 1 from survey.job_participant jp
       where jp.job_id = p_job_id and jp.user_id = private.uid()
     ) then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Updated job description'), v_job.org_id);
  update survey.job
     set description = v_desc,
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

REVOKE EXECUTE ON FUNCTION job_update_description(p_job_id uuid, p_expected_row_version integer, p_description text, p_reason text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION job_update_description(p_job_id uuid, p_expected_row_version integer, p_description text, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_update_description(p_job_id uuid, p_expected_row_version integer, p_description text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_update_description(p_job_id uuid, p_expected_row_version integer, p_description text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_update_description(p_job_id uuid, p_expected_row_version integer, p_description text, p_reason text) TO int_surveyor;

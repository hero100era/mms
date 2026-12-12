-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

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
  if v_role not in ('int_coordinator', 'int_manager', 'int_compliance', 'int_surveyor', 'int_auditor') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_role in ('int_surveyor', 'int_auditor') then
    if v_job.lead_user_id is null or v_job.lead_user_id <> private.uid() then
      raise exception 'insufficient_authority' using errcode = '42501';
    end if;
  elsif v_role <> 'int_compliance' then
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

GRANT EXECUTE ON FUNCTION job_participant_set(p_job_id uuid, p_user_id uuid, p_is_trainee boolean, p_is_monitor boolean, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_participant_set(p_job_id uuid, p_user_id uuid, p_is_trainee boolean, p_is_monitor boolean, p_reason text) TO int_surveyor;

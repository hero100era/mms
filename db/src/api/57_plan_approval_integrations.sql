-- Plan Approval Management (ADR-0046) — PA-8 (Survey Handover & Ship Approved Plans) & PA-9 (TOCA Integration)

-- ============================================================================
-- Views
-- ============================================================================

create or replace view api.pa_survey_attention with (security_invoker = true) as
select
  sav.id,
  sav.letter_item_id,
  li.letter_id,
  l.letter_no,
  l.project_id,
  p.project_no,
  p.title as project_title,
  li.document_id,
  d.document_no,
  d.title as document_title,
  d.discipline_row_code,
  li.revision_id,
  r.revision_label,
  li.determination,
  li.conditions_text,
  li.verification_scope,
  sav.project_vessel_id,
  sav.ship_id,
  s.name as ship_name,
  s.imo_number,
  s.yard_hull_no,
  sav.survey_job_id,
  sav.status,
  sav.verified_by,
  private.user_display_name(sav.verified_by) as verified_by_name,
  sav.verified_at,
  sav.verification_note,
  sav.evidence_document_id,
  sav.created_at,
  sav.updated_at,
  sav.row_version
from pa.survey_attention_verification sav
join pa.letter_item li on li.id = sav.letter_item_id
join pa.letter l on l.id = li.letter_id
join pa.project p on p.id = l.project_id
join pa.document d on d.id = li.document_id
join pa.document_revision r on r.id = li.revision_id
join fleet.ship s on s.id = sav.ship_id;

grant select on api.pa_survey_attention to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create or replace view api.pa_ship_approved_documents with (security_invoker = true) as
select
  pv.ship_id,
  p.id as project_id,
  p.project_no,
  p.project_kind,
  d.id as document_id,
  d.document_no,
  d.title as document_title,
  d.discipline_row_code,
  private.pa_discipline_label(d.discipline_row_code) as discipline_label,
  d.plan_type_code,
  r.id as revision_id,
  r.revision_label,
  r.core_version_id,
  li.id as letter_item_id,
  l.id as letter_id,
  l.letter_no,
  l.issued_at,
  l.pdf_document_id,
  l.pdf_version_id,
  li.determination,
  li.conditions_text,
  li.requires_survey_verification,
  li.verification_scope
from pa.item_vessel iv
join pa.project_vessel pv on pv.id = iv.project_vessel_id
join pa.letter_item li on li.id = iv.letter_item_id
join pa.letter l on l.id = li.letter_id
join pa.project p on p.id = l.project_id
join pa.document d on d.id = li.document_id
join pa.document_revision r on r.id = li.revision_id
where l.status = 'issued'
  and li.determination in ('approved', 'approved_with_comments', 'examined_no_objection');

grant select on api.pa_ship_approved_documents to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- ============================================================================
-- RPCs
-- ============================================================================

create or replace function api.pa_survey_attention_verify(
  p_verification_id uuid,
  p_status text,
  p_verification_note text,
  p_survey_job_id uuid default null,
  p_evidence_document_id uuid default null,
  p_expected_row_version int default 1,
  p_reason text default null
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sav pa.survey_attention_verification;
  v_ship fleet.ship;
  v_new_ver int;
begin
  perform private.assert_not_break_glass('pa.survey_attention.verify');
  perform private.assert_authority('pa.survey_attention.verify');

  if p_status not in ('verified', 'waived') then
    raise exception 'invalid_verification_status' using errcode = '22023';
  end if;
  if p_verification_note is null or btrim(p_verification_note) = '' then
    raise exception 'verification_note_required' using errcode = '22023';
  end if;

  select * into v_sav from pa.survey_attention_verification where id = p_verification_id for update;
  if not found then
    raise exception 'survey_attention_not_found' using errcode = 'P0002';
  end if;
  if v_sav.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_sav.status <> 'open' then
    raise exception 'survey_attention_already_closed' using errcode = '40001';
  end if;

  select * into v_ship from fleet.ship where id = v_sav.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if p_survey_job_id is not null then
    if not exists (
      select 1 from survey.job j
       where j.id = p_survey_job_id
         and j.ship_id = v_sav.ship_id
    ) then
      raise exception 'survey_job_ship_mismatch' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), btrim(p_verification_note)));

  update pa.survey_attention_verification
     set status = p_status,
         verified_by = private.uid(),
         verified_at = now(),
         verification_note = btrim(p_verification_note),
         survey_job_id = coalesce(p_survey_job_id, survey_job_id),
         evidence_document_id = coalesce(p_evidence_document_id, evidence_document_id)
   where id = v_sav.id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.survey_attention.verified',
    'success',
    'pa_survey_attention',
    v_sav.id,
    v_ship.responsible_office_unit_id,
    coalesce(nullif(btrim(p_reason), ''), btrim(p_verification_note)),
    jsonb_build_object(
      'ship_id', v_sav.ship_id,
      'letter_item_id', v_sav.letter_item_id,
      'status', p_status,
      'survey_job_id', p_survey_job_id
    )
  );

  return v_new_ver;
end;
$$;

revoke all on function api.pa_survey_attention_verify(uuid, text, text, uuid, uuid, int, text) from public;
grant execute on function api.pa_survey_attention_verify(uuid, text, text, uuid, uuid, int, text) to
  int_surveyor, int_manager, int_compliance;

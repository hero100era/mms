-- ===== schema: pa =====

set local search_path = pa;

alter table pa.document_revision
  add column if not exists stamped_core_version_id uuid,
  add column if not exists stamped_at timestamptz,
  add column if not exists stamped_by uuid;

alter table pa.document_revision
  add constraint document_revision_stamped_version_uk unique (stamped_core_version_id),
  add constraint document_revision_stamped_distinct_ck check (stamped_core_version_id is null or stamped_core_version_id <> core_version_id),
  add constraint document_revision_stamped_version_fk foreign key (stamped_core_version_id) references core.document_version (id);

-- ===== schema: api =====

set local search_path = api;

create or replace view api.pa_document_revisions with (security_invoker = true) as
select
  r.id,
  r.document_id,
  d.project_id,
  d.document_no,
  d.title as document_title,
  d.discipline_row_code,
  d.plan_type_code,
  d.primary_discipline_id,
  r.revision_label,
  r.core_version_id,
  cv.document_id as core_document_id,
  cv.revision_no as core_revision_no,
  cv.file_name,
  cv.mime_type,
  cv.byte_size,
  cv.scan_status,
  cv.storage_path,
  r.submission_id,
  sub.submission_no,
  sub.status as submission_status,
  r.status,
  coalesce(
    (select array_agg(rv.project_vessel_id order by rv.project_vessel_id)
       from pa.revision_vessel rv where rv.revision_id = r.id),
    '{}'::uuid[]
  ) as project_vessel_ids,
  (select count(*)::int from pa.revision_vessel rv where rv.revision_id = r.id) as vessel_count,
  r.created_at,
  r.created_by,
  r.updated_at,
  r.updated_by,
  r.row_version,
  r.stamped_core_version_id,
  scv.document_id as stamped_core_document_id,
  scv.revision_no as stamped_core_revision_no,
  scv.file_name as stamped_file_name,
  scv.mime_type as stamped_mime_type,
  scv.byte_size as stamped_byte_size,
  scv.scan_status as stamped_scan_status,
  r.stamped_at,
  r.stamped_by
from pa.document_revision r
join pa.document d on d.id = r.document_id
join core.document_version cv on cv.id = r.core_version_id
left join core.document_version scv on scv.id = r.stamped_core_version_id
join pa.submission sub on sub.id = r.submission_id;

grant select on api.pa_document_revisions to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create or replace function api.pa_revision_attach_stamped(
  p_revision_id uuid,
  p_stamped_core_version_id uuid,
  p_reason text default null
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rev pa.document_revision%rowtype;
  v_cv record;
  v_new_ver int;
begin
  if private.active_role() not in ('int_surveyor', 'int_coordinator', 'int_manager') then
    raise exception 'unauthorized' using errcode = '42501';
  end if;

  select * into v_rev from pa.document_revision where id = p_revision_id for update;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;

  if v_rev.status in ('withdrawn', 'superseded') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  perform private.pa_assert_document_writable(v_rev.document_id);

  if p_stamped_core_version_id = v_rev.core_version_id then
    raise exception 'stamped_version_same_as_original' using errcode = '22023';
  end if;

  select cv.id, cd.entity_type, cd.entity_id
    into v_cv
    from core.document_version cv
    join core.document cd on cd.id = cv.document_id
   where cv.id = p_stamped_core_version_id;
  if not found or v_cv.entity_type <> 'pa_document' or v_cv.entity_id <> v_rev.document_id then
    raise exception 'document_version_mismatch' using errcode = '22023';
  end if;

  perform private.set_change_context(
    coalesce(nullif(btrim(p_reason), ''), 'Stamped/approved drawing attached to revision')
  );

  begin
    update pa.document_revision
       set stamped_core_version_id = p_stamped_core_version_id,
           stamped_at = now(),
           stamped_by = private.uid()
     where id = p_revision_id
    returning row_version into v_new_ver;
  exception when unique_violation then
    raise exception 'stamped_version_already_attached' using errcode = '23505';
  end;

  return v_new_ver;
end;
$$;

grant execute on function api.pa_revision_attach_stamped(uuid, uuid, text) to
  int_surveyor, int_coordinator, int_manager;
revoke execute on function api.pa_revision_attach_stamped(uuid, uuid, text) from public;

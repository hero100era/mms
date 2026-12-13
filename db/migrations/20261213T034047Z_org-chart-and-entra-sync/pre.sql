-- Pre-migration constraint ordering fix for survey.checklist_entry_finding_fk.
-- pgschema sorts checklist_entry before finding_line alphabetically, so ensure
-- survey.finding_line(job_id, id) unique constraint exists before schema.sql adds the FK.
do $$
begin
  if not exists (
    select 1
      from pg_constraint c
      join pg_class t on t.oid = c.conrelid
      join pg_namespace n on n.oid = t.relnamespace
     where n.nspname = 'survey'
       and t.relname = 'finding_line'
       and c.conname = 'finding_line_job_id_id_uk'
  ) then
    alter table survey.finding_line
      add constraint finding_line_job_id_id_uk unique (job_id, id);
  end if;
end $$;

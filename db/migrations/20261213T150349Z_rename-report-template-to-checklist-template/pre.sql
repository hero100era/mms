-- Pre-migration cleanup for renaming core.report_template -> core.checklist_template
-- and survey.checklist_entry.report_by/at -> recorded_by/at.
drop view if exists api.report_templates;

alter table core.checklist_template_version
  drop constraint if exists checklist_template_version_checklist_template_code_fkey;

alter table survey.checklist_entry
  drop constraint if exists checklist_entry_report_by_fk;

alter table survey.checklist_entry
  rename column report_by to recorded_by;

alter table survey.checklist_entry
  rename column report_at to recorded_at;

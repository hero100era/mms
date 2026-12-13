-- Pre-migration rename for core.checklist_template_version.report_template_code -> checklist_template_code.
-- Drops dependent view api.report_templates and replaces the old FK constraint name so
-- pgschema recreates the FK constraint and view cleanly while preserving all version rows.

drop view if exists api.report_templates;

alter table core.checklist_template_version
  drop constraint if exists checklist_template_version_report_template_code_fkey;

alter table core.checklist_template_version
  rename column report_template_code to checklist_template_code;

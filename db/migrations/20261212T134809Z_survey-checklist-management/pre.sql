-- Pre-migration cleanup for ADR-0040 (Survey Checklist Management).
-- Drops dependent api.report_templates view before dropping legacy columns on core.checklist_section,
-- and clears unversioned legacy seed rows so template_version_id NOT NULL can be applied and re-seeded.

drop view if exists api.report_templates;
delete from core.checklist_section;
delete from core.report_template where code = 'CLS-AS-01';

CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS checklist_item_section_code_uk ON core.checklist_item (section_id, code) WHERE (code IS NOT NULL);

CREATE INDEX CONCURRENTLY IF NOT EXISTS checklist_section_ver_ix ON core.checklist_section (template_version_id);

CREATE INDEX CONCURRENTLY IF NOT EXISTS checklist_entry_carried_job_ix ON survey.checklist_entry (carried_from_job_id) WHERE (carried_from_job_id IS NOT NULL);

CREATE INDEX CONCURRENTLY IF NOT EXISTS checklist_entry_finding_ix ON survey.checklist_entry (finding_line_id);

CREATE INDEX CONCURRENTLY IF NOT EXISTS checklist_entry_jc_ix ON survey.checklist_entry (job_checklist_id);

CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS checklist_entry_line_item_node_uk ON survey.checklist_entry (survey_line_id, item_id, COALESCE(ship_breakdown_node_id, '00000000-0000-0000-0000-000000000000'::uuid)) WHERE (item_id IS NOT NULL);

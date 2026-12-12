CREATE INDEX CONCURRENTLY IF NOT EXISTS checklist_item_notation_ix ON core.checklist_item (required_notation_id);

CREATE INDEX CONCURRENTLY IF NOT EXISTS checklist_section_template_ix ON core.checklist_section (report_template_code);

CREATE INDEX CONCURRENTLY IF NOT EXISTS report_template_workflow_type_ix ON core.report_template (workflow_type_code);

CREATE INDEX CONCURRENTLY IF NOT EXISTS job_workflow_type_ix ON survey.job (report_workflow_type_code);

CREATE INDEX CONCURRENTLY IF NOT EXISTS job_review_report_ix ON survey.job_review (job_report_id);

CREATE INDEX CONCURRENTLY IF NOT EXISTS survey_audit_cycle_ix ON fleet.survey_audit (survey_cycle_id);

CREATE INDEX CONCURRENTLY IF NOT EXISTS survey_audit_due_ix ON fleet.survey_audit (due_date) WHERE (is_active IS TRUE);

CREATE INDEX CONCURRENTLY IF NOT EXISTS survey_audit_satisfied_by_ix ON fleet.survey_audit (satisfied_by_survey_audit_id);

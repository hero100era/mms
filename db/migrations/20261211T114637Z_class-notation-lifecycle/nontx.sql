CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS ship_class_notation_current_uk ON fleet.ship_class_notation (ship_id, notation_id) WHERE (is_current IS TRUE);

CREATE INDEX CONCURRENTLY IF NOT EXISTS ship_class_notation_approved_by_ix ON fleet.ship_class_notation (approved_by);

CREATE INDEX CONCURRENTLY IF NOT EXISTS ship_class_notation_job_ix ON fleet.ship_class_notation (job_id);

CREATE INDEX CONCURRENTLY IF NOT EXISTS ship_class_notation_survey_req_ix ON fleet.ship_class_notation (survey_request_id);

CREATE INDEX CONCURRENTLY IF NOT EXISTS survey_audit_ship_notation_ix ON fleet.survey_audit (ship_class_notation_id);

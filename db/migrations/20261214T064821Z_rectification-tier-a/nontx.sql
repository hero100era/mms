CREATE INDEX CONCURRENTLY IF NOT EXISTS certificate_superseded_by_ix ON fleet.certificate (superseded_by_id);

CREATE INDEX CONCURRENTLY IF NOT EXISTS certificate_line_posted_report_ix ON survey.certificate_line (posted_report_id);

CREATE INDEX CONCURRENTLY IF NOT EXISTS finding_line_posted_report_ix ON survey.finding_line (posted_report_id);

CREATE INDEX CONCURRENTLY IF NOT EXISTS survey_line_posted_report_ix ON survey.survey_line (posted_report_id);

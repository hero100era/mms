CREATE INDEX CONCURRENTLY IF NOT EXISTS job_report_onboard_approved_by_ix ON survey.job_report (onboard_approved_by);

CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS job_report_open_uk ON survey.job_report (job_id) WHERE status IN ('draft'::text, 'onboard_approved'::text, 'countersign_pending'::text, 'under_review'::text, 'approved'::text);

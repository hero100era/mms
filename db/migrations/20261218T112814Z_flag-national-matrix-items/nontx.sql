CREATE INDEX CONCURRENTLY IF NOT EXISTS certificate_type_flag_ix ON core.certificate_type (flag_code) WHERE (flag_code IS NOT NULL);

CREATE INDEX CONCURRENTLY IF NOT EXISTS plan_approval_type_flag_ix ON core.plan_approval_type (flag_code) WHERE (flag_code IS NOT NULL);

CREATE INDEX CONCURRENTLY IF NOT EXISTS survey_audit_catalog_flag_ix ON core.survey_audit_catalog (flag_code) WHERE (flag_code IS NOT NULL);

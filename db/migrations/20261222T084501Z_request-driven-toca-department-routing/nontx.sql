CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS class_adm_request_uk ON survey.class_admission_assessment (survey_request_id) WHERE (survey_request_id IS NOT NULL);

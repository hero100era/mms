CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS classification_society_own_uk ON core.classification_society (is_own_society) WHERE (is_own_society IS TRUE);

CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS class_adm_final_job_uk ON survey.class_admission_assessment (final_entry_job_id) WHERE (final_entry_job_id IS NOT NULL);

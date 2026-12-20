CREATE INDEX CONCURRENTLY IF NOT EXISTS certificate_template_cert_status_ix ON core.certificate_template (cert_code, status);

CREATE INDEX CONCURRENTLY IF NOT EXISTS certificate_template_resolve_ix ON core.certificate_template (cert_code, flag_code, validity_type, document_outcome_code) WHERE (status = 'published'::text) AND (is_active = true);

CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS certificate_utn_uk ON fleet.certificate (utn) WHERE (utn IS NOT NULL);

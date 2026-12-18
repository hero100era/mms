CREATE INDEX CONCURRENTLY IF NOT EXISTS certificate_type_convention_ix ON core.certificate_type (convention_code) WHERE (convention_code IS NOT NULL);

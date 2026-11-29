-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE VIEW survey_audit_catalog WITH (security_invoker=true) AS
 SELECT id,
    code,
    name,
    item_kind,
    description,
    certificate_type_code,
    survey_audit_type_code,
    is_statutory,
    is_mandatory,
    is_periodical,
    window_before::text AS window_before,
    window_after::text AS window_after,
    window_before IS NOT NULL OR window_after IS NOT NULL AS has_window_period
   FROM core.survey_audit_catalog
  WHERE is_active IS TRUE
  ORDER BY item_kind, name, code;

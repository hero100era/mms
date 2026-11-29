-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE VIEW ship_survey_audits WITH (security_invoker=true) AS
 SELECT sa.id,
    sa.ship_id,
    sa.org_id,
    sa.certificate_type_code,
    sa.certificate_id,
    sa.survey_catalog_id,
    sac.code AS survey_catalog_code,
    sac.name AS survey_catalog_name,
    sac.item_kind,
    sa.description,
    sa.last_held_date,
    sa.place_held,
    sa.next_due_date,
    sa.postponement_date,
    sa.schedule_status,
    sas.name AS schedule_status_name,
    sa.range_from_date,
    sa.range_to_date,
    sa.fee,
    sa.is_ordered,
    sa.is_active,
    sa.created_at,
    sa.updated_at,
    sac.is_periodical AS survey_catalog_is_periodical
   FROM fleet.survey_audit sa
     LEFT JOIN core.survey_audit_catalog sac ON sac.id = sa.survey_catalog_id
     LEFT JOIN core.survey_audit_status sas ON sas.code::text = sa.schedule_status::text;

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
    is_periodical
   FROM core.survey_audit_catalog
  WHERE is_active IS TRUE
  ORDER BY item_kind, name, code;

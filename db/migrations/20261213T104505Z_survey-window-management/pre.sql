-- Pre-migration cleanup for survey window management (due_date / window_from / window_to).
-- Drops dependent api views and fleet.survey_audit_due_ix before schema.sql replaces the
-- legacy next_due_date / range_from_date / range_to_date columns, so pgschema recreates
-- both views (with grants) in schema.sql and survey_audit_due_ix concurrently in nontx.sql.
drop view if exists api.notation_suspension_candidates;
drop view if exists api.ship_survey_audits;
drop index if exists fleet.survey_audit_due_ix;

-- Drop views that depend on the old 5-arg private.render_notation_token signature
-- before schema.sql replaces it with the 6-arg signature and recreates the views.
drop view if exists api.notation_suspension_candidates;
drop view if exists api.ship_class_notations;

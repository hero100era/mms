-- Drop dependent API views before dropping core.class_notation.required_qualification_code.
-- schema.sql recreates both views and restores all SELECT grants in the same transaction.
drop view if exists api.class_notations;
drop view if exists api.ship_class_notations;

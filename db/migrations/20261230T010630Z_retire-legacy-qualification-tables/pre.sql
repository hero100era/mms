-- Drop dependent API views before dropping legacy qual.* tables so pgschema
-- recreates the updated views cleanly without cascade-drop ordering conflicts.
drop view if exists api.qualifications;
drop view if exists api.staff_qualifications;
drop view if exists api.training_courses;
drop view if exists api.practical_training_logs;
drop view if exists api.activity_monitoring_records;

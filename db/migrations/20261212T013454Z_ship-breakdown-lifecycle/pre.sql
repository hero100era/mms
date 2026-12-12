-- Pre-migration cleanup for ADR-0038 (Ship Breakdown Lifecycle).
-- Drops legacy integer-PK ship_breakdown tables and dependent views before rebuilding
-- them with UUIDv7 primary keys, and converts survey.checklist_entry* foreign keys to uuid.

drop view if exists api.ship_breakdown_node_particulars;
drop view if exists api.ship_breakdown_nodes;
drop view if exists api.ship_breakdowns;
drop view if exists api.ship_finding_comments;
drop view if exists api.ships;

alter table survey.checklist_entry_particular drop constraint if exists checklist_entry_particular_node_fk;
alter table survey.checklist_entry_particular alter column ship_breakdown_node_id type uuid using null::uuid;

alter table survey.checklist_entry drop constraint if exists checklist_entry_node_fk;
alter table survey.checklist_entry alter column ship_breakdown_node_id type uuid using null::uuid;

drop table if exists fleet.ship_breakdown_node_particular cascade;
drop table if exists fleet.ship_breakdown_node cascade;
drop table if exists fleet.ship_breakdown cascade;

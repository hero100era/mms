-- Pre-migration view drops so api.ship_breakdown_nodes and api.breakdown_template_nodes
-- can include equipment_type cleanly before pgschema recreates them.

drop view if exists api.ship_breakdown_nodes;
drop view if exists api.breakdown_template_nodes;

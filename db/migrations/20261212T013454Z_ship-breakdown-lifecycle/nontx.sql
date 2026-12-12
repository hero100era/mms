CREATE INDEX CONCURRENTLY IF NOT EXISTS breakdown_template_node_notation_ix ON core.breakdown_template_node (class_notation_id);

CREATE INDEX CONCURRENTLY IF NOT EXISTS finding_comment_breakdown_node_ix ON fleet.finding_comment (ship_breakdown_node_id);

CREATE INDEX CONCURRENTLY IF NOT EXISTS ship_breakdown_node_replaces_ix ON fleet.ship_breakdown_node (replaces_node_id);

CREATE INDEX CONCURRENTLY IF NOT EXISTS ship_breakdown_node_ship_ix ON fleet.ship_breakdown_node (ship_id, status);

CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS uq_ship_node_live_code ON fleet.ship_breakdown_node (ship_breakdown_id, code) WHERE ((status)::text = 'active'::text);

CREATE INDEX CONCURRENTLY IF NOT EXISTS finding_line_breakdown_node_ix ON survey.finding_line (ship_breakdown_node_id);

CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS survey_request_item_req_sbsi_uk ON survey.survey_request_item (survey_request_id, ship_breakdown_survey_item_id) WHERE (ship_breakdown_survey_item_id IS NOT NULL);

CREATE INDEX CONCURRENTLY IF NOT EXISTS survey_request_item_sbsi_ix ON survey.survey_request_item (ship_breakdown_survey_item_id);

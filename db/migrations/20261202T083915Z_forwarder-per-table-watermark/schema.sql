-- ===== schema: audit_trail  (pgschema 1.14.1) =====

set local search_path = audit_trail;

ALTER TABLE forwarder_watermark ADD COLUMN last_change_log_tx_id xid8 DEFAULT '0'::xid8 NOT NULL;

ALTER TABLE forwarder_watermark ADD COLUMN last_event_tx_id xid8 DEFAULT '0'::xid8 NOT NULL;

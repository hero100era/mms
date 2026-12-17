-- ===== schema: audit_trail  (pgschema 1.14.1) =====

set local search_path = audit_trail;

CREATE TABLE IF NOT EXISTS change_log (
    id bigint GENERATED ALWAYS AS IDENTITY,
    occurred_at timestamptz DEFAULT clock_timestamp() NOT NULL,
    tx_id xid8 DEFAULT pg_current_xact_id() NOT NULL,
    schema_name text NOT NULL,
    table_name text NOT NULL,
    op character(1) NOT NULL,
    row_id uuid,
    row_key text,
    old_row jsonb,
    new_row jsonb,
    changed_cols text[],
    actor_id uuid,
    actor_label text,
    db_role text NOT NULL,
    session_id uuid,
    auth_method text,
    on_behalf_of uuid,
    initiated_by uuid,
    request_id text,
    trace_id text,
    source text NOT NULL,
    client_ip inet,
    reason text,
    CONSTRAINT change_log_pk PRIMARY KEY (id),
    CONSTRAINT change_log_op_ck CHECK (op IN ('I'::bpchar, 'U'::bpchar, 'D'::bpchar)),
    CONSTRAINT change_log_source_ck CHECK (source IN ('web'::text, 'job'::text, 'import'::text, 'integration'::text, 'dba'::text, 'break_glass'::text))
);

CREATE INDEX IF NOT EXISTS change_log_row_key_ix ON change_log (schema_name, table_name, row_key);

CREATE INDEX IF NOT EXISTS change_log_subject_ix ON change_log (schema_name, table_name, row_id);

CREATE INDEX IF NOT EXISTS change_log_tx_ix ON change_log (tx_id);

ALTER TABLE change_log ENABLE ROW LEVEL SECURITY;

CREATE POLICY change_log_read ON change_log FOR SELECT TO audit_sealer, int_compliance, int_sysadmin, worker USING (true);

CREATE TABLE IF NOT EXISTS controlled_column (
    schema_name text,
    table_name text,
    column_name text,
    regulated_event_type text,
    description text NOT NULL,
    CONSTRAINT controlled_column_pk PRIMARY KEY (schema_name, table_name, column_name)
);

ALTER TABLE controlled_column ENABLE ROW LEVEL SECURITY;

CREATE POLICY controlled_column_read ON controlled_column FOR SELECT TO audit_sealer, int_compliance, int_manager, int_sysadmin, worker USING (true);

CREATE TABLE IF NOT EXISTS crypto_shred_key (
    subject_id uuid,
    key_status text DEFAULT 'active' NOT NULL,
    algorithm text DEFAULT 'AES-256-GCM' NOT NULL,
    encrypted_key text NOT NULL,
    key_fingerprint text NOT NULL,
    created_at timestamptz DEFAULT clock_timestamp() NOT NULL,
    shredded_at timestamptz,
    shredded_by uuid,
    shred_reason text,
    CONSTRAINT crypto_shred_key_pk PRIMARY KEY (subject_id),
    CONSTRAINT crypto_shred_key_status_ck CHECK (key_status IN ('active'::text, 'shredded'::text))
);

CREATE INDEX IF NOT EXISTS crypto_shred_key_status_ix ON crypto_shred_key (key_status);

ALTER TABLE crypto_shred_key ENABLE ROW LEVEL SECURITY;

CREATE POLICY crypto_shred_key_insert ON crypto_shred_key FOR INSERT TO audit_sealer, int_sysadmin, worker WITH CHECK (true);

CREATE POLICY crypto_shred_key_read ON crypto_shred_key FOR SELECT TO audit_sealer, int_compliance, int_sysadmin, worker USING (true);

CREATE TABLE IF NOT EXISTS entra_sync_cursor (
    tenant_id uuid,
    sync_kind text DEFAULT 'users_delta',
    delta_link text NOT NULL,
    updated_at timestamptz DEFAULT clock_timestamp() NOT NULL,
    last_run_id bigint,
    CONSTRAINT entra_sync_cursor_pk PRIMARY KEY (tenant_id, sync_kind),
    CONSTRAINT entra_sync_cursor_kind_ck CHECK (sync_kind = 'users_delta'::text)
);

ALTER TABLE entra_sync_cursor ENABLE ROW LEVEL SECURITY;

CREATE POLICY entra_sync_cursor_read ON entra_sync_cursor FOR SELECT TO int_compliance, int_sysadmin, worker USING (true);

CREATE POLICY entra_sync_cursor_write ON entra_sync_cursor TO int_sysadmin, worker USING (true) WITH CHECK (true);

CREATE TABLE IF NOT EXISTS entra_sync_run (
    id bigint GENERATED ALWAYS AS IDENTITY,
    run_at timestamptz DEFAULT clock_timestamp() NOT NULL,
    status text NOT NULL,
    users_checked integer DEFAULT 0 NOT NULL,
    users_deprovisioned integer DEFAULT 0 NOT NULL,
    deprovisioned_user_ids uuid[] DEFAULT '{}'::uuid[] NOT NULL,
    error_message text,
    detail jsonb DEFAULT '{}' NOT NULL,
    CONSTRAINT entra_sync_run_pk PRIMARY KEY (id),
    CONSTRAINT entra_sync_run_status_ck CHECK (status IN ('clean'::text, 'deprovisioned'::text, 'failed'::text))
);

CREATE INDEX IF NOT EXISTS entra_sync_run_time_ix ON entra_sync_run (run_at);

ALTER TABLE entra_sync_run ENABLE ROW LEVEL SECURITY;

CREATE POLICY entra_sync_run_insert ON entra_sync_run FOR INSERT TO int_sysadmin, worker WITH CHECK (true);

CREATE POLICY entra_sync_run_read ON entra_sync_run FOR SELECT TO audit_sealer, int_compliance, int_sysadmin, worker USING (true);

CREATE TABLE IF NOT EXISTS excluded_column (
    schema_name text,
    table_name text,
    column_name text,
    mode text NOT NULL,
    reason text NOT NULL,
    CONSTRAINT excluded_column_pk PRIMARY KEY (schema_name, table_name, column_name),
    CONSTRAINT excluded_column_mode_ck CHECK (mode IN ('omit'::text, 'mask'::text))
);

ALTER TABLE excluded_column ENABLE ROW LEVEL SECURITY;

CREATE POLICY excluded_column_read ON excluded_column FOR SELECT TO audit_sealer, int_compliance, int_sysadmin, worker USING (true);

CREATE TABLE IF NOT EXISTS forwarder_watermark (
    sink_id text,
    last_change_log_id bigint DEFAULT 0 NOT NULL,
    last_event_id bigint DEFAULT 0 NOT NULL,
    last_change_log_tx_id xid8 DEFAULT '0'::xid8 NOT NULL,
    last_event_tx_id xid8 DEFAULT '0'::xid8 NOT NULL,
    last_tx_id xid8,
    last_forwarded_at timestamptz DEFAULT clock_timestamp() NOT NULL,
    forwarded_batch_count bigint DEFAULT 0 NOT NULL,
    forwarded_record_count bigint DEFAULT 0 NOT NULL,
    last_batch_hash text,
    updated_at timestamptz DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT forwarder_watermark_pk PRIMARY KEY (sink_id)
);

ALTER TABLE forwarder_watermark ENABLE ROW LEVEL SECURITY;

CREATE POLICY forwarder_watermark_insert ON forwarder_watermark FOR INSERT TO audit_sealer, int_sysadmin, worker WITH CHECK (true);

CREATE POLICY forwarder_watermark_read ON forwarder_watermark FOR SELECT TO int_compliance USING (true);

CREATE POLICY forwarder_watermark_update ON forwarder_watermark FOR UPDATE TO audit_sealer, int_sysadmin, worker USING (true) WITH CHECK (true);

CREATE POLICY forwarder_watermark_write ON forwarder_watermark FOR SELECT TO audit_sealer, int_sysadmin, worker USING (true);

CREATE TABLE IF NOT EXISTS malware_scan_run (
    id bigint GENERATED ALWAYS AS IDENTITY,
    run_at timestamptz DEFAULT clock_timestamp() NOT NULL,
    version_id uuid,
    document_id uuid,
    file_name text NOT NULL,
    sha256 bytea NOT NULL,
    byte_size bigint NOT NULL,
    scanner_engine text NOT NULL,
    status text NOT NULL,
    threat_name text,
    quarantine_path text NOT NULL,
    promoted_path text,
    scanned_by text NOT NULL,
    detail jsonb DEFAULT '{}' NOT NULL,
    CONSTRAINT malware_scan_run_pk PRIMARY KEY (id),
    CONSTRAINT malware_scan_run_byte_size_ck CHECK (byte_size >= 0),
    CONSTRAINT malware_scan_run_sha256_ck CHECK (octet_length(sha256) = 32),
    CONSTRAINT malware_scan_run_status_ck CHECK (status IN ('clean'::text, 'infected'::text, 'error'::text))
);

CREATE INDEX IF NOT EXISTS malware_scan_run_status_ix ON malware_scan_run (status, run_at);

CREATE INDEX IF NOT EXISTS malware_scan_run_time_ix ON malware_scan_run (run_at);

CREATE INDEX IF NOT EXISTS malware_scan_run_version_ix ON malware_scan_run (version_id);

ALTER TABLE malware_scan_run ENABLE ROW LEVEL SECURITY;

CREATE POLICY malware_scan_run_insert ON malware_scan_run FOR INSERT TO int_sysadmin, worker WITH CHECK (true);

CREATE POLICY malware_scan_run_read ON malware_scan_run FOR SELECT TO audit_sealer, int_compliance, int_sysadmin, worker USING (true);

CREATE TABLE IF NOT EXISTS reconciliation_run (
    id bigint GENERATED ALWAYS AS IDENTITY,
    run_at timestamptz DEFAULT clock_timestamp() NOT NULL,
    window_start timestamptz NOT NULL,
    window_end timestamptz NOT NULL,
    from_xid xid8,
    to_xid xid8,
    checked_change_count integer NOT NULL,
    checked_event_count integer NOT NULL,
    discrepancy_count integer NOT NULL,
    status text NOT NULL,
    detail jsonb DEFAULT '{}' NOT NULL,
    CONSTRAINT reconciliation_run_pk PRIMARY KEY (id),
    CONSTRAINT reconciliation_run_status_ck CHECK (status IN ('clean'::text, 'discrepancies_found'::text, 'failed'::text))
);

CREATE INDEX IF NOT EXISTS reconciliation_run_time_ix ON reconciliation_run (run_at);

ALTER TABLE reconciliation_run ENABLE ROW LEVEL SECURITY;

CREATE POLICY reconciliation_run_insert ON reconciliation_run FOR INSERT TO audit_sealer, worker WITH CHECK (true);

CREATE POLICY reconciliation_run_read ON reconciliation_run FOR SELECT TO audit_sealer, int_compliance, int_sysadmin, worker USING (true);

CREATE TABLE IF NOT EXISTS reconciliation_discrepancy (
    id bigint GENERATED ALWAYS AS IDENTITY,
    run_id bigint NOT NULL,
    detected_at timestamptz DEFAULT clock_timestamp() NOT NULL,
    change_log_id bigint NOT NULL,
    tx_id xid8 NOT NULL,
    schema_name text NOT NULL,
    table_name text NOT NULL,
    column_name text NOT NULL,
    row_id uuid,
    discrepancy_type text NOT NULL,
    details jsonb DEFAULT '{}' NOT NULL,
    CONSTRAINT reconciliation_discrepancy_pk PRIMARY KEY (id),
    CONSTRAINT reconciliation_discrepancy_change_fk FOREIGN KEY (change_log_id) REFERENCES change_log (id),
    CONSTRAINT reconciliation_discrepancy_run_fk FOREIGN KEY (run_id) REFERENCES reconciliation_run (id),
    CONSTRAINT reconciliation_discrepancy_type_ck CHECK (discrepancy_type IN ('missing_event'::text, 'mismatched_event_type'::text, 'event_failure_outcome'::text, 'unauthorized_mutation'::text))
);

CREATE INDEX IF NOT EXISTS reconciliation_discrepancy_change_ix ON reconciliation_discrepancy (change_log_id);

CREATE INDEX IF NOT EXISTS reconciliation_discrepancy_run_ix ON reconciliation_discrepancy (run_id);

CREATE INDEX IF NOT EXISTS reconciliation_discrepancy_tx_ix ON reconciliation_discrepancy (tx_id);

ALTER TABLE reconciliation_discrepancy ENABLE ROW LEVEL SECURITY;

CREATE POLICY reconciliation_discrepancy_insert ON reconciliation_discrepancy FOR INSERT TO audit_sealer, worker WITH CHECK (true);

CREATE POLICY reconciliation_discrepancy_read ON reconciliation_discrepancy FOR SELECT TO audit_sealer, int_compliance, int_sysadmin, worker USING (true);

CREATE TABLE IF NOT EXISTS retention_class (
    class_code text,
    name text NOT NULL,
    description text NOT NULL,
    statutory_retention_years integer,
    active_db_retention_years integer,
    disposition_policy text NOT NULL,
    requires_worm boolean DEFAULT true NOT NULL,
    crypto_shred_eligible boolean DEFAULT false NOT NULL,
    CONSTRAINT retention_class_pk PRIMARY KEY (class_code),
    CONSTRAINT retention_class_disposition_ck CHECK (disposition_policy IN ('cold_archive'::text, 'cold_immutable'::text, 'seal_and_worm'::text, 'perpetual'::text))
);

ALTER TABLE retention_class ENABLE ROW LEVEL SECURITY;

CREATE POLICY retention_class_read ON retention_class FOR SELECT TO audit_sealer, ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (true);

CREATE TABLE IF NOT EXISTS event_type (
    code text,
    description text NOT NULL,
    regulated boolean NOT NULL,
    reason_required boolean DEFAULT false NOT NULL,
    retention_class text,
    CONSTRAINT event_type_pk PRIMARY KEY (code),
    CONSTRAINT event_type_retention_class_fk FOREIGN KEY (retention_class) REFERENCES retention_class (class_code)
);

ALTER TABLE event_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY event_type_read ON event_type FOR SELECT TO audit_sealer, ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (true);

CREATE TABLE IF NOT EXISTS event (
    id bigint GENERATED ALWAYS AS IDENTITY,
    occurred_at timestamptz DEFAULT clock_timestamp() NOT NULL,
    tx_id xid8 DEFAULT pg_current_xact_id() NOT NULL,
    event_type text NOT NULL,
    outcome text NOT NULL,
    actor_id uuid,
    session_id uuid,
    db_role text NOT NULL,
    auth_method text,
    on_behalf_of uuid,
    initiated_by uuid,
    actor_title text,
    actor_grade integer,
    actor_unit_id uuid,
    authority_rule_id uuid,
    subject_type text,
    subject_id uuid,
    subject_revision integer,
    scope_unit_id uuid,
    request_id text,
    trace_id text,
    source text NOT NULL,
    client_ip inet,
    user_agent text,
    reason text,
    detail jsonb DEFAULT '{}' NOT NULL,
    CONSTRAINT event_pk PRIMARY KEY (id),
    CONSTRAINT event_type_fk FOREIGN KEY (event_type) REFERENCES event_type (code),
    CONSTRAINT event_detail_size_ck CHECK (pg_column_size(detail) < 8192),
    CONSTRAINT event_outcome_ck CHECK (outcome IN ('success'::text, 'failure'::text, 'denied'::text))
);

CREATE INDEX IF NOT EXISTS event_scope_ix ON event (scope_unit_id, occurred_at);

CREATE INDEX IF NOT EXISTS event_subject_ix ON event (subject_type, subject_id);

CREATE INDEX IF NOT EXISTS event_tx_ix ON event (tx_id);

ALTER TABLE event ENABLE ROW LEVEL SECURITY;

CREATE POLICY event_manager_read ON event FOR SELECT TO int_manager USING ((scope_unit_id = ANY (( SELECT private.my_offices() AS my_offices)::uuid[])) OR (scope_unit_id = ANY (( SELECT private.my_units() AS my_units)::uuid[])));

CREATE POLICY event_own_read ON event FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (actor_id = private.uid());

CREATE POLICY event_read ON event FOR SELECT TO audit_sealer, int_compliance, int_sysadmin, worker USING (true);

CREATE TABLE IF NOT EXISTS regulated_function (
    function_schema text,
    function_name text,
    event_type text NOT NULL,
    action_code text,
    description text NOT NULL,
    CONSTRAINT regulated_function_pk PRIMARY KEY (function_schema, function_name),
    CONSTRAINT regulated_function_event_type_fk FOREIGN KEY (event_type) REFERENCES event_type (code)
);

ALTER TABLE regulated_function ENABLE ROW LEVEL SECURITY;

CREATE POLICY regulated_function_read ON regulated_function FOR SELECT TO int_compliance, int_coordinator, int_hr, int_manager, int_sysadmin USING (true);

CREATE TABLE IF NOT EXISTS retention_purge_run (
    id bigint GENERATED ALWAYS AS IDENTITY,
    executed_at timestamptz DEFAULT clock_timestamp() NOT NULL,
    executed_by text DEFAULT SESSION_USER NOT NULL,
    retention_class text NOT NULL,
    cutoff_time timestamptz NOT NULL,
    max_sealed_xid xid8 NOT NULL,
    change_log_purged_count integer NOT NULL,
    event_purged_count integer NOT NULL,
    reason text NOT NULL,
    status text NOT NULL,
    CONSTRAINT retention_purge_run_pk PRIMARY KEY (id),
    CONSTRAINT retention_purge_run_class_fk FOREIGN KEY (retention_class) REFERENCES retention_class (class_code),
    CONSTRAINT retention_purge_run_status_ck CHECK (status IN ('completed'::text, 'failed'::text))
);

CREATE INDEX IF NOT EXISTS retention_purge_run_time_ix ON retention_purge_run (executed_at);

ALTER TABLE retention_purge_run ENABLE ROW LEVEL SECURITY;

CREATE POLICY retention_purge_run_insert ON retention_purge_run FOR INSERT TO audit_sealer, int_sysadmin, worker WITH CHECK (true);

CREATE POLICY retention_purge_run_read ON retention_purge_run FOR SELECT TO audit_sealer, int_compliance, int_sysadmin, worker USING (true);

CREATE TABLE IF NOT EXISTS seal (
    id bigint GENERATED ALWAYS AS IDENTITY,
    sealed_at timestamptz DEFAULT clock_timestamp() NOT NULL,
    sealed_by text DEFAULT SESSION_USER NOT NULL,
    from_xid xid8 NOT NULL,
    to_xid xid8 NOT NULL,
    change_log_count integer NOT NULL,
    event_count integer NOT NULL,
    batch_hash text NOT NULL,
    prev_seal_hash text NOT NULL,
    seal_hash text NOT NULL,
    worm_uri text NOT NULL,
    worm_sha256 text NOT NULL,
    CONSTRAINT seal_pk PRIMARY KEY (id),
    CONSTRAINT seal_hash_uk UNIQUE (seal_hash),
    CONSTRAINT seal_horizon_uk UNIQUE (from_xid, to_xid),
    CONSTRAINT seal_prev_hash_uk UNIQUE (prev_seal_hash),
    CONSTRAINT seal_counts_ck CHECK (change_log_count >= 0 AND event_count >= 0),
    CONSTRAINT seal_hashes_length_ck CHECK (batch_hash ~ '^[0-9a-f]{64}$'::text AND prev_seal_hash ~ '^[0-9a-f]{64}$'::text AND seal_hash ~ '^[0-9a-f]{64}$'::text AND worm_sha256 ~ '^[0-9a-f]{64}$'::text),
    CONSTRAINT seal_xid_range_ck CHECK (from_xid < to_xid)
);

CREATE INDEX IF NOT EXISTS seal_hash_ix ON seal (seal_hash);

CREATE INDEX IF NOT EXISTS seal_xid_ix ON seal (from_xid, to_xid);

ALTER TABLE seal ENABLE ROW LEVEL SECURITY;

CREATE POLICY seal_insert ON seal FOR INSERT TO audit_sealer WITH CHECK (true);

CREATE POLICY seal_read ON seal FOR SELECT TO audit_sealer, int_compliance, int_sysadmin USING (true);

CREATE TABLE IF NOT EXISTS seal_verification (
    seal_id bigint,
    verified_at timestamptz DEFAULT clock_timestamp(),
    status text NOT NULL,
    detail jsonb DEFAULT '{}' NOT NULL,
    CONSTRAINT seal_verification_pkey PRIMARY KEY (seal_id, verified_at),
    CONSTRAINT seal_verification_seal_id_fkey FOREIGN KEY (seal_id) REFERENCES seal (id) ON DELETE CASCADE,
    CONSTRAINT seal_verification_status_ck CHECK (status IN ('PASS'::text, 'FAIL'::text))
);

CREATE INDEX IF NOT EXISTS seal_verification_seal_ix ON seal_verification (seal_id, verified_at DESC);

ALTER TABLE seal_verification ENABLE ROW LEVEL SECURITY;

CREATE POLICY seal_verification_insert ON seal_verification FOR INSERT TO audit_sealer WITH CHECK (true);

CREATE POLICY seal_verification_read ON seal_verification FOR SELECT TO audit_sealer, int_compliance, int_sysadmin, worker USING (true);

CREATE TABLE IF NOT EXISTS table_retention_policy (
    schema_name text,
    table_name text,
    retention_class text NOT NULL,
    description text NOT NULL,
    CONSTRAINT table_retention_policy_pk PRIMARY KEY (schema_name, table_name),
    CONSTRAINT table_retention_policy_fk FOREIGN KEY (retention_class) REFERENCES retention_class (class_code)
);

ALTER TABLE table_retention_policy ENABLE ROW LEVEL SECURITY;

CREATE POLICY table_retention_policy_read ON table_retention_policy FOR SELECT TO audit_sealer, int_compliance, int_manager, int_sysadmin, worker USING (true);

CREATE OR REPLACE TRIGGER change_log_append_only
    BEFORE UPDATE OR DELETE ON change_log
    FOR EACH ROW
    EXECUTE FUNCTION private.change_log_append_only();

CREATE OR REPLACE TRIGGER change_log_no_truncate
    BEFORE TRUNCATE ON change_log
    FOR EACH STATEMENT
    EXECUTE FUNCTION private.audit_no_truncate();

CREATE OR REPLACE TRIGGER crypto_shred_key_guard
    BEFORE UPDATE OR DELETE ON crypto_shred_key
    FOR EACH ROW
    EXECUTE FUNCTION private.crypto_shred_key_guard();

CREATE OR REPLACE TRIGGER crypto_shred_key_no_truncate
    BEFORE TRUNCATE ON crypto_shred_key
    FOR EACH STATEMENT
    EXECUTE FUNCTION private.audit_no_truncate();

CREATE OR REPLACE TRIGGER entra_sync_run_append_only
    BEFORE UPDATE OR DELETE ON entra_sync_run
    FOR EACH ROW
    EXECUTE FUNCTION private.reconciliation_append_only();

CREATE OR REPLACE TRIGGER entra_sync_run_no_truncate
    BEFORE TRUNCATE ON entra_sync_run
    FOR EACH STATEMENT
    EXECUTE FUNCTION private.audit_no_truncate();

CREATE OR REPLACE TRIGGER event_append_only
    BEFORE UPDATE OR DELETE ON event
    FOR EACH ROW
    EXECUTE FUNCTION private.event_append_only();

CREATE OR REPLACE TRIGGER event_no_truncate
    BEFORE TRUNCATE ON event
    FOR EACH STATEMENT
    EXECUTE FUNCTION private.audit_no_truncate();

CREATE OR REPLACE TRIGGER forwarder_watermark_monotonic
    BEFORE UPDATE ON forwarder_watermark
    FOR EACH ROW
    EXECUTE FUNCTION private.forwarder_watermark_monotonic();

CREATE OR REPLACE TRIGGER forwarder_watermark_no_truncate
    BEFORE TRUNCATE ON forwarder_watermark
    FOR EACH STATEMENT
    EXECUTE FUNCTION private.audit_no_truncate();

CREATE OR REPLACE TRIGGER malware_scan_run_append_only
    BEFORE UPDATE OR DELETE ON malware_scan_run
    FOR EACH ROW
    EXECUTE FUNCTION private.reconciliation_append_only();

CREATE OR REPLACE TRIGGER malware_scan_run_no_truncate
    BEFORE TRUNCATE ON malware_scan_run
    FOR EACH STATEMENT
    EXECUTE FUNCTION private.audit_no_truncate();

CREATE OR REPLACE TRIGGER reconciliation_discrepancy_append_only
    BEFORE UPDATE OR DELETE ON reconciliation_discrepancy
    FOR EACH ROW
    EXECUTE FUNCTION private.reconciliation_append_only();

CREATE OR REPLACE TRIGGER reconciliation_discrepancy_no_truncate
    BEFORE TRUNCATE ON reconciliation_discrepancy
    FOR EACH STATEMENT
    EXECUTE FUNCTION private.audit_no_truncate();

CREATE OR REPLACE TRIGGER reconciliation_run_append_only
    BEFORE UPDATE OR DELETE ON reconciliation_run
    FOR EACH ROW
    EXECUTE FUNCTION private.reconciliation_append_only();

CREATE OR REPLACE TRIGGER reconciliation_run_no_truncate
    BEFORE TRUNCATE ON reconciliation_run
    FOR EACH STATEMENT
    EXECUTE FUNCTION private.audit_no_truncate();

CREATE OR REPLACE TRIGGER retention_purge_run_append_only
    BEFORE UPDATE OR DELETE ON retention_purge_run
    FOR EACH ROW
    EXECUTE FUNCTION private.retention_purge_run_append_only();

CREATE OR REPLACE TRIGGER retention_purge_run_no_truncate
    BEFORE TRUNCATE ON retention_purge_run
    FOR EACH STATEMENT
    EXECUTE FUNCTION private.audit_no_truncate();

CREATE OR REPLACE TRIGGER seal_append_only
    BEFORE UPDATE OR DELETE ON seal
    FOR EACH ROW
    EXECUTE FUNCTION private.seal_append_only();

CREATE OR REPLACE TRIGGER seal_chain_guard
    BEFORE INSERT ON seal
    FOR EACH ROW
    EXECUTE FUNCTION private.seal_chain_guard();

CREATE OR REPLACE TRIGGER seal_no_truncate
    BEFORE TRUNCATE ON seal
    FOR EACH STATEMENT
    EXECUTE FUNCTION private.audit_no_truncate();

CREATE OR REPLACE TRIGGER seal_verification_append_only
    BEFORE UPDATE OR DELETE ON seal_verification
    FOR EACH ROW
    EXECUTE FUNCTION private.reconciliation_append_only();

CREATE OR REPLACE TRIGGER seal_verification_no_truncate
    BEFORE TRUNCATE ON seal_verification
    FOR EACH STATEMENT
    EXECUTE FUNCTION private.audit_no_truncate();

GRANT SELECT ON TABLE change_log TO audit_sealer;

GRANT SELECT ON TABLE change_log TO int_compliance;

GRANT SELECT ON TABLE change_log TO int_sysadmin;

GRANT SELECT ON TABLE change_log TO worker;

GRANT SELECT ON TABLE controlled_column TO audit_sealer;

GRANT SELECT ON TABLE controlled_column TO int_compliance;

GRANT SELECT ON TABLE controlled_column TO int_manager;

GRANT SELECT ON TABLE controlled_column TO int_sysadmin;

GRANT SELECT ON TABLE controlled_column TO worker;

GRANT INSERT, SELECT ON TABLE crypto_shred_key TO audit_sealer;

GRANT SELECT ON TABLE crypto_shred_key TO int_compliance;

GRANT INSERT, SELECT ON TABLE crypto_shred_key TO int_sysadmin;

GRANT INSERT, SELECT ON TABLE crypto_shred_key TO worker;

GRANT SELECT ON TABLE entra_sync_cursor TO int_compliance;

GRANT INSERT, SELECT, UPDATE ON TABLE entra_sync_cursor TO int_sysadmin;

GRANT INSERT, SELECT, UPDATE ON TABLE entra_sync_cursor TO worker;

GRANT SELECT ON TABLE entra_sync_run TO int_compliance;

GRANT INSERT, SELECT ON TABLE entra_sync_run TO int_sysadmin;

GRANT INSERT, SELECT ON TABLE entra_sync_run TO worker;

GRANT SELECT ON TABLE event TO audit_sealer;

GRANT SELECT ON TABLE event TO ext_user;

GRANT SELECT ON TABLE event TO int_auditor;

GRANT SELECT ON TABLE event TO int_compliance;

GRANT SELECT ON TABLE event TO int_coordinator;

GRANT SELECT ON TABLE event TO int_finance;

GRANT SELECT ON TABLE event TO int_hr;

GRANT SELECT ON TABLE event TO int_manager;

GRANT SELECT ON TABLE event TO int_surveyor;

GRANT SELECT ON TABLE event TO int_sysadmin;

GRANT SELECT ON TABLE event TO int_training;

GRANT SELECT ON TABLE event TO int_viewer;

GRANT SELECT ON TABLE event TO worker;

GRANT SELECT ON TABLE event_type TO audit_sealer;

GRANT SELECT ON TABLE event_type TO ext_user;

GRANT SELECT ON TABLE event_type TO int_auditor;

GRANT SELECT ON TABLE event_type TO int_compliance;

GRANT SELECT ON TABLE event_type TO int_coordinator;

GRANT SELECT ON TABLE event_type TO int_finance;

GRANT SELECT ON TABLE event_type TO int_hr;

GRANT SELECT ON TABLE event_type TO int_manager;

GRANT SELECT ON TABLE event_type TO int_surveyor;

GRANT SELECT ON TABLE event_type TO int_sysadmin;

GRANT SELECT ON TABLE event_type TO int_training;

GRANT SELECT ON TABLE event_type TO int_viewer;

GRANT SELECT ON TABLE event_type TO worker;

GRANT SELECT ON TABLE excluded_column TO audit_sealer;

GRANT SELECT ON TABLE excluded_column TO int_compliance;

GRANT SELECT ON TABLE excluded_column TO int_sysadmin;

GRANT SELECT ON TABLE excluded_column TO worker;

GRANT INSERT, SELECT, UPDATE ON TABLE forwarder_watermark TO audit_sealer;

GRANT SELECT ON TABLE forwarder_watermark TO int_compliance;

GRANT INSERT, SELECT, UPDATE ON TABLE forwarder_watermark TO int_sysadmin;

GRANT INSERT, SELECT, UPDATE ON TABLE forwarder_watermark TO worker;

GRANT SELECT ON TABLE malware_scan_run TO audit_sealer;

GRANT SELECT ON TABLE malware_scan_run TO int_compliance;

GRANT INSERT, SELECT ON TABLE malware_scan_run TO int_sysadmin;

GRANT INSERT, SELECT ON TABLE malware_scan_run TO worker;

GRANT INSERT, SELECT ON TABLE reconciliation_discrepancy TO audit_sealer;

GRANT SELECT ON TABLE reconciliation_discrepancy TO int_compliance;

GRANT SELECT ON TABLE reconciliation_discrepancy TO int_sysadmin;

GRANT INSERT, SELECT ON TABLE reconciliation_discrepancy TO worker;

GRANT INSERT, SELECT ON TABLE reconciliation_run TO audit_sealer;

GRANT SELECT ON TABLE reconciliation_run TO int_compliance;

GRANT SELECT ON TABLE reconciliation_run TO int_sysadmin;

GRANT INSERT, SELECT ON TABLE reconciliation_run TO worker;

GRANT SELECT ON TABLE regulated_function TO int_compliance;

GRANT SELECT ON TABLE regulated_function TO int_coordinator;

GRANT SELECT ON TABLE regulated_function TO int_hr;

GRANT SELECT ON TABLE regulated_function TO int_manager;

GRANT SELECT ON TABLE regulated_function TO int_sysadmin;

GRANT SELECT ON TABLE retention_class TO audit_sealer;

GRANT SELECT ON TABLE retention_class TO ext_user;

GRANT SELECT ON TABLE retention_class TO int_auditor;

GRANT SELECT ON TABLE retention_class TO int_compliance;

GRANT SELECT ON TABLE retention_class TO int_coordinator;

GRANT SELECT ON TABLE retention_class TO int_finance;

GRANT SELECT ON TABLE retention_class TO int_hr;

GRANT SELECT ON TABLE retention_class TO int_manager;

GRANT SELECT ON TABLE retention_class TO int_surveyor;

GRANT SELECT ON TABLE retention_class TO int_sysadmin;

GRANT SELECT ON TABLE retention_class TO int_training;

GRANT SELECT ON TABLE retention_class TO int_viewer;

GRANT SELECT ON TABLE retention_class TO worker;

GRANT INSERT, SELECT ON TABLE retention_purge_run TO audit_sealer;

GRANT SELECT ON TABLE retention_purge_run TO int_compliance;

GRANT INSERT, SELECT ON TABLE retention_purge_run TO int_sysadmin;

GRANT INSERT, SELECT ON TABLE retention_purge_run TO worker;

GRANT INSERT, SELECT ON TABLE seal TO audit_sealer;

GRANT SELECT ON TABLE seal TO int_compliance;

GRANT SELECT ON TABLE seal TO int_sysadmin;

GRANT INSERT, SELECT ON TABLE seal_verification TO audit_sealer;

GRANT SELECT ON TABLE seal_verification TO int_compliance;

GRANT SELECT ON TABLE seal_verification TO int_sysadmin;

GRANT SELECT ON TABLE seal_verification TO worker;

GRANT SELECT ON TABLE table_retention_policy TO audit_sealer;

GRANT SELECT ON TABLE table_retention_policy TO int_compliance;

GRANT SELECT ON TABLE table_retention_policy TO int_manager;

GRANT SELECT ON TABLE table_retention_policy TO int_sysadmin;

GRANT SELECT ON TABLE table_retention_policy TO worker;

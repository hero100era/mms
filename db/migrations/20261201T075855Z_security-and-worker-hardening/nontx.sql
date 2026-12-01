CREATE INDEX CONCURRENTLY IF NOT EXISTS login_attempt_ip_at_ix ON iam.login_attempt (client_ip, at);

CREATE INDEX CONCURRENTLY IF NOT EXISTS login_attempt_name_at_ix ON iam.login_attempt (login_name, at);

CREATE INDEX CONCURRENTLY IF NOT EXISTS reconciliation_discrepancy_change_ix ON audit_trail.reconciliation_discrepancy (change_log_id);

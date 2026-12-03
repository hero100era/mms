# Migration review: 20261203T121128Z_remediation-sync

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed: syncs security-hardening, scope/authority enforcement, audit-trail forwarder watermark monotonicity, upload finalize lease & SHA-256 verification, quarantine scan lease attempt counters, composite survey line FK integrity, and least-privilege function grants across schemas.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (verified after `pre.sql` ordering and `post.sql` re-grants).

## Destructive changes

Re-creates functions whose signatures or return types changed (`claim_quarantine_scan`, `release_quarantine_scan_claim`, `document_create_version`, `upload_claim_for_finalize`, `emergency_*`), tightens `PRIVATE` execute privileges on internal helper functions (`assert_authority`, `assert_in_scope`, `set_change_context`), and replaces constraints with stricter `RESTRICT` / composite FK / range checks.

## Rollback / Forward-Fix Strategy

Forward-fix migration restoring previous function signatures, grants, and constraint definitions if required.
allow-destructive: DROP FUNCTION IF EXISTS claim_quarantine_scan(uuid) — REMEDIATION — return type changed from boolean to integer scan_attempts counter; recreated immediately with grants restored in post.sql.
allow-destructive: DROP FUNCTION IF EXISTS release_quarantine_scan_claim(uuid, text) — REMEDIATION — replaced by 3-argument version accepting optional p_expected_attempts guard.
allow-destructive: DROP FUNCTION IF EXISTS document_create_version(text, uuid, text, text, text, text, bigint, bytea, text) — REMEDIATION — replaced by 10-argument overload adding optional p_upload_id binding.
allow-destructive: DROP FUNCTION IF EXISTS upload_claim_for_finalize(uuid, text, uuid, text, text) — REMEDIATION — return table expanded with sha256 and byte_size for finalize verification; grants restored in post.sql.
allow-destructive: DROP FUNCTION IF EXISTS emergency_suspend_user(uuid, text), emergency_revoke_sessions(uuid, text), emergency_revoke_assignment(uuid, text) — REMEDIATION — recreated with updated operator/audit hardening.
allow-destructive: REVOKE EXECUTE ON FUNCTION assert_authority, assert_in_scope, set_change_context, release_quarantine_scan_claim — REMEDIATION — tightens execute grants on internal private helpers to least privilege.
allow-destructive: ALTER TABLE DROP CONSTRAINT — REMEDIATION — drops existing constraints solely to replace them immediately with ON DELETE RESTRICT, composite FK, or tightened CHECK constraints (NOT VALID + VALIDATE).

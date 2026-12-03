# Migration review: 20261202T104053Z_scan-claim-lease

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed: scan claims become a database lease: claim_quarantine_scan flips a pending (or expired with budget remaining) version to 'scanning' with a deadline and parks exhausted claims in 'error', document_version_record_scan refuses verdicts from expired claims, and release_quarantine_scan_claim returns a failed pre-scan to the queue. get_quarantine_scan_target now exposes the lease columns so the worker can observe claim state without direct table access. This stops two workers scanning one version and stops a crashed worker stranding it.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None. New functions and columns; no rows removed.

## Rollback / Forward-Fix Strategy

Forward-fix migration restoring the previous function bodies.
allow-destructive: REVOKE EXECUTE ON FUNCTION claim_quarantine_scan(uuid) FROM PUBLIC — CODE-REVIEW — removes default PUBLIC execute on a new function; no existing role loses a capability.
allow-destructive: REVOKE EXECUTE ON FUNCTION release_quarantine_scan_claim(uuid, text) FROM PUBLIC — CODE-REVIEW — removes default PUBLIC execute on a new function; no existing role loses a capability.
allow-destructive: REVOKE EXECUTE ON FUNCTION scan_claim_lease() FROM PUBLIC — CODE-REVIEW — removes default PUBLIC execute on a new function; no existing role loses a capability.
allow-destructive: DROP FUNCTION IF EXISTS get_quarantine_scan_target(uuid) — CODE-REVIEW — immediately recreated with the two new lease-observability columns and explicit capability grants.
allow-destructive: DROP FUNCTION IF EXISTS document_version_record_scan(uuid, text, text, text, text, jsonb) — CODE-REVIEW — immediately recreated with an optional default-NULL fencing token parameter and identical capability grants.
allow-destructive: REVOKE EXECUTE ON FUNCTION document_version_record_scan(uuid, text, text, text, text, jsonb, integer) FROM PUBLIC — CODE-REVIEW — removes default PUBLIC execute on the recreated function; worker and int_sysadmin grants restated.
allow-destructive: ALTER TABLE document_version DROP CONSTRAINT document_version_scan_status_ck — CODE-REVIEW — immediately re-added in the same migration with 'scanning' added to the allowed states, validated in place; no data loss.

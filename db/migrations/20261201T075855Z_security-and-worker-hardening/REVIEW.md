# Migration review: 20261201T075855Z_security-and-worker-hardening

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed (hardens outbox worker lease ownership, quarantine/finalize state machine, audit retention active-window enforcement, crypto_shred_key UPDATE revocation, break-glass worker drill grant, and writable org membership checks).
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP FUNCTION IF EXISTS private.job_heartbeat(uuid, integer) / private.job_complete(uuid, text, text, text, integer) — WORKER-HARDENING — Replace superseded worker outbox functions with signatures accepting p_worker_id without keeping backward-compatibility overloads.
allow-destructive: DROP CONSTRAINT upload_state_ck / authority_rule_sysadmin_ck / seal_hashes_length_ck — SECURITY-HARDENING — Replaced immediately in the same transaction with updated check constraints (adding 'finalizing', cert/compliance rules, and hex hash format checks).
allow-destructive: REVOKE UPDATE ON TABLE audit_trail.crypto_shred_key — AUDIT-HARDENING — Direct table UPDATE removed for operational/worker roles so key shredding flows strictly through SECURITY DEFINER private.shred_subject_key().

## Rollback / Forward-Fix Strategy

Forward-fix migration restoring previous function signatures, constraints, or grants if needed; `nontx.sql` concurrent indexes can be dropped independently with `DROP INDEX CONCURRENTLY`.

# Migration review: 20261204T014036Z_audit-trail

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason (none; clean initial domain layer creation).
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (initial empty table creation).
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed: Tamper-evident technical audit trail: change log, security events, cryptographic seals, reconciliation runs, retention policies, and excluded columns.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (verified by `npm run db:check`).

## Destructive changes

None (initial schema layer creation for audit_trail).

allow-destructive: BEFORE TRUNCATE triggers on audit_trail tables — DESIGN-BASELINE — append-only protection triggers block TRUNCATE on audit tables (keyword TRUNCATE triggers static check); no destructive DDL is present.

## Rollback / Forward-Fix Strategy

Design-stage consolidated baseline layer; roll back by dropping/rebuilding the scratch database or issuing a forward-fix migration.

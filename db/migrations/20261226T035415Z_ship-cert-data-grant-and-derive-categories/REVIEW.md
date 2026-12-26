# Migration review: 20261226T035415Z_ship-cert-data-grant-and-derive-categories

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None. Additive table-level `SELECT` grants and `ext_user` RLS policy on `fleet.ship_certificate_data` (matching `api.ship_certificate_data` `security_invoker = true`), plus `CREATE OR REPLACE FUNCTION api.job_report_certificate_line_upsert` to deterministically derive `category` and `internal_category` when omitted.

## Rollback / forward-fix strategy

Forward-fix preferred: the table `SELECT` grants and `ext_user` RLS policy are purely additive, and `api.job_report_certificate_line_upsert` preserves its signature while continuing to honor explicit `p_category` and `p_internal_category` arguments. Any adjustment to derivation rules or grants can be applied via a subsequent forward migration.

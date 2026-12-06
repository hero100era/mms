# Migration review: 20261206T070722Z_architecture-refactor

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason (none).
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed: wraps RLS `private.my_*()` calls in scalar-subquery `InitPlan` casts, centralizes role/vessel-scope guards (`private.assert_role_in`, `private.assert_ship_in_scope`), adds `api.survey_request_detail` read RPC, and creates `fleet.ship_search_fts_ix` concurrently; no data migration or object removal.
- [x] `nontx.sql` statements are independent of the transactional part (`CREATE INDEX CONCURRENTLY` on `fleet.ship`).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP/RECREATE RLS policies in same transaction to wrap private.my_*() calls in scalar-subquery InitPlan casts (PERF-01); no tables, columns, or data are dropped.

## Rollback / Forward-Fix Strategy

Roll back by issuing a forward-fix migration dropping `fleet.ship_search_fts_ix`, `api.survey_request_detail`, `private.assert_role_in`, and `private.assert_ship_in_scope` and restoring the prior inline guards/policies, or rebuild the scratch/acceptance database from baseline.

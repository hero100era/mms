allow-destructive: pre-production schema rebuild for ADR-0038 (replaces legacy integer-PK fleet.ship_breakdown* tables with UUIDv7 lifecycle tables, drops duplicate fleet.ship.breakdown_template_id, and converts survey.checklist_entry*.ship_breakdown_node_id to uuid).

# Migration review: 20261212T013454Z_ship-breakdown-lifecycle

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

<!-- allow-destructive: <statement> — <ticket> — <reason> -->

## Rollback strategy
Revert to the prior schema snapshot before running `npm run db:migrate`; pre-production database with no live customer breakdown records.

# Migration review: 20261226T025046Z_own-society-view-and-remove-mms

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None in `schema.sql` (`api.classification_societies` appends `is_own_society` via `CREATE OR REPLACE VIEW`; functions update via `CREATE OR REPLACE FUNCTION`). In `post.sql`, the invalid `'MMS'` row in `core.classification_society` is idempotently removed after reassigning any legacy references to `private.own_society_code()`.

## Rollback / Forward-Fix Strategy

- **Forward-fix preferred**: All schema changes are additive/non-breaking (`api.classification_societies.is_own_society`, dynamic `private.own_society_code()` in certificate verification/rendering).
- **Database rollback (if needed)**: Re-insert `'MMS'` into `core.classification_society` if required or restore from pre-migration snapshot / PITR and redeploy commit `6543e54`.

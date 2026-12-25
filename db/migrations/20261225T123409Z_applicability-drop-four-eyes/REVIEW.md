# Migration review: 20261225T123409Z_applicability-drop-four-eyes

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP COLUMN submitted_by — APP-NO-4EYES — Deterministic vessel applicability evaluation no longer uses 4-eyes submit/approve workflow.
allow-destructive: DROP COLUMN submitted_at — APP-NO-4EYES — Deterministic vessel applicability evaluation no longer uses 4-eyes submit/approve workflow.
allow-destructive: DROP COLUMN approved_by — APP-NO-4EYES — Deterministic vessel applicability evaluation no longer uses 4-eyes submit/approve workflow.
allow-destructive: DROP COLUMN approved_at — APP-NO-4EYES — Deterministic vessel applicability evaluation no longer uses 4-eyes submit/approve workflow.
allow-destructive: DROP FUNCTION IF EXISTS ship_applicability_submit(uuid, integer, text) — APP-NO-4EYES — Replaced by direct Evaluate -> Activate & Sync Obligations workflow.
allow-destructive: DROP FUNCTION IF EXISTS ship_applicability_approve(uuid, integer, text) — APP-NO-4EYES — Replaced by direct Evaluate -> Activate & Sync Obligations workflow.
allow-destructive: DROP VIEW IF EXISTS ship_applicability_assessments RESTRICT — APP-NO-4EYES — Recreated in same migration without removed 4-eyes columns.
allow-destructive: drop view if exists api.ship_applicability_assessments — APP-NO-4EYES — Dropped in pre.sql so schema.sql can drop dependent columns before recreating the view.

## Rollback / Forward-Fix Strategy

- **Forward-fix preferred**: Because this migration drops the unused `submitted_by/at` and `approved_by/at` columns and `ship_applicability_submit` / `ship_applicability_approve` RPCs, roll forward with a corrective migration if any activation rule or role permission needs adjustment.
- **Database rollback (if needed)**: Restore from the pre-migration PostgreSQL snapshot / point-in-time recovery (PITR) taken immediately before deployment, and redeploy commit `26faa2b`.

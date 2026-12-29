# Migration review: 20261229T134142Z_two-stage-trainee-progression

## Summary
- Implements RO Code / IACS PR 7 two-stage `T` (Trainee) → `Q`/`L` (Qualified/Lead) qualification progression across training plan functions:
  - `api.training_plan_create`: For `target_level = 'T'` targets, enrolls only Theoretical (`T`) modules (skipping Practical `P` modules unless another target in the plan requires `Q`/`L`), and syncs theoretical modules immediately if `p_require_approval = false`.
  - `qual.refresh_training_plan_targets`: Respects `target_level = 'T'` (only `T` modules required for `ready_for_grant`), and for active plans targeting `Q`/`L`, automatically grants Stage 1 `T` (Trainee) in `qual.staff_matrix_entry` once all required Theoretical (`T`) modules for a target are completed (idempotent; never downgrades an existing active or suspended matrix entry).
  - `api.training_plan_recommend_target` & `api.training_plan_grant_target`: Require only `T` modules for `target_level = 'T'` targets, and both `T` + `P` modules for `Q`/`L` targets.
  - `api.training_plan_get`: Returns `current_matrix_level` and `trainee_granted_at` per target so the plan detail UI displays Stage 1 (`T` Trainee) status before Stage 2 (`Q`/`L`) grant.

## Checklist
- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason (none — function-only `CREATE OR REPLACE` changes).
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (none).
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed (Stage 1 `T` entries are audit-logged via `qual.matrix.updated` and do not grant independent survey authority, which requires `level in ('Q', 'L')`).
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (verified by `db:plan`).

## Destructive changes
None.

## Rollback / Forward-Fix Strategy
Forward-fix: issue a follow-up migration restoring the prior bodies of `qual.refresh_training_plan_targets`, `api.training_plan_create`, `api.training_plan_get`, `api.training_plan_recommend_target`, and `api.training_plan_grant_target` via `CREATE OR REPLACE FUNCTION`. Any auto-granted Stage 1 `T` entries carry `training_plan_id` and `grant_reason` starting with `'Stage 1 Trainee (T)'` for straightforward auditing or revocation if needed.

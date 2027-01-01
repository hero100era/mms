# Migration Review — `20270101T012257Z_unify-authority-rules`

## Summary
Unifies 28 API mutation RPCs across `10_org.sql` and `60a`–`60d` from ad-hoc `caller_role()` / `assert_role_in()` checks to `private.assert_authority()` backed by `iam.authority_rule` (7 new action codes plus `hr.position.set` on `api.position_proposal_bulk_confirm`, with break-glass prohibitions on qualification grant/remedial/training-plan actions).

## Checklist
- [x] Schema diff generated via `pgschema` and verified round-trip clean.
- [x] All `SECURITY DEFINER` routines retain `set search_path = ''`, explicit grants, and `revoke all ... from public`.
- [x] Seed data (`db/seed/020_iam_reference.sql`) and `docs/org/default-role-rules.md` updated in lockstep.
- [x] Existing `int_sysadmin` and `worker` bypasses preserved where explicitly authorized; no permission widening.

## Rollback / Forward-Fix Strategy
This migration only updates `CREATE OR REPLACE FUNCTION` bodies in `api.*` (zero table/column DDL changes). Forward-fix or rollback restores the prior function definitions via a subsequent migration without data loss.

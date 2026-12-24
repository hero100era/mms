# Migration History Normalization Transition Runbook

## Current State

Per `db/FIRST_PRODUCTION_BASELINE.json`:

- `status`: `NOT_ESTABLISHED`
- `policy`: `PRE_PRODUCTION_NORMALIZATION`
- Active pre-production migration chain: 19 migrations from `20261217T092001Z_private-and-core` through `20261223T135604Z_qual-assert-capability`.

During pre-production normalization, existing migration files may be squashed or re-ordered only while no production database exists.

## Transition to Immutable Production Baseline

Before cutting the first production release:

1. **Confirm zero production instances** rely on the pre-production migration chain.
2. **Freeze the baseline** by running `npm run db:baseline:freeze` against a clean database bootstrapped from the final pre-production migration chain.
3. **Update `db/FIRST_PRODUCTION_BASELINE.json`** to mark the baseline as established, recording the release commit SHA, lockfile hash (`db/migrations.lock.json`), and timestamp.
4. **Verify baseline integrity** via `npm run db:baseline:verify` and `npm run release:check`.
5. **Lock historical migrations**: After the baseline is established, all committed migrations become strictly append-only. Any schema correction must be delivered as a new forward migration (and corresponding revert/verification check).

## Rollback & Recovery Policy

- Never edit or delete a migration that has been recorded in `db/migrations.lock.json` after the production baseline is established.
- Use `npm run drill:restore` to verify backup restoration before every major release.

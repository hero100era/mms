# Migration History Normalization Transition Runbook

## Current State

Per `db/FIRST_PRODUCTION_BASELINE.json`:

- `status`: `NOT_ESTABLISHED`
- `policy`: `PRE_PRODUCTION_NORMALIZATION`
- Active pre-production migration chain: 22 migrations from `20261217T092001Z_private-and-core` through `20261225T004019Z_report-line-require-row-version` (previewed in `docs/review/production-baseline-preview.lock.json`).

During pre-production normalization, existing migration files may be squashed or re-ordered only while no production database exists.

## Persistent Database Inventory & Transition Checklist

Before freezing `FIRST_PRODUCTION_BASELINE`:

1. **Inventory all persistent environments**: List every non-ephemeral database instance (dev, staging, QA, UAT, sandbox) and record which migration chain (`schema_migrations` history) each instance currently runs.
2. **Classify recreate-safe vs. preserve-required databases**:
   - **Disposable / recreate-safe environments** (local dev, CI, ephemeral test DBs): Rebuild cleanly from the normalized chain (`npm run db:reset`).
   - **Persistent environments that must preserve data**: Never reset or rewrite `schema_migrations` in place without an approved backup and recovery plan. Design, rehearse on a restored copy (`npm run drill:restore`), and verify a forward-only transition script before touching the environment.
3. **Confirm zero production instances** rely on any pre-normalization migration history.

## Transition to Immutable Production Baseline

Before cutting the first production release:

1. **Complete the persistent database inventory** above and sign off on transition readiness.
2. **Freeze the baseline** by running `npm run db:baseline:freeze -- --release-id <id> --approvers <list>` against a clean database bootstrapped from the final pre-production migration chain.
3. **Update `db/FIRST_PRODUCTION_BASELINE.json`** to mark the baseline as established, recording the release commit SHA, lockfile hash (`db/migrations.lock.json`), and timestamp.
4. **Verify baseline integrity** via `npm run db:baseline:verify` and `npm run release:check`.
5. **Lock historical migrations**: After the baseline is established, all committed migrations become strictly append-only. Any schema correction must be delivered as a new forward migration (and corresponding revert/verification check).

## Rollback & Recovery Policy

- Never edit or delete a migration that has been recorded in `db/migrations.lock.json` after the production baseline is established.
- Never reset or rewrite persistent migration history without an approved backup and tested restore plan.
- Use `npm run drill:restore` to verify backup restoration before every major release.

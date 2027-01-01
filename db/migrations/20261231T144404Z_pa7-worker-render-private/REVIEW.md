# Migration Review: 20261231T144404Z_pa7-worker-render-private

Status: APPROVED
allow-destructive: Pre-production prototype; moves worker-only pa_letter_render_complete from api to private schema to match worker role privileges.

## Summary
- Moves `pa_letter_render_complete` from `api` to `private` schema (granted to `worker`).

## Rollback / Forward-Fix Strategy
Pre-production prototype; forward-fix or reset via `npm run db:reset -- --force`.

# Migration Review: 20261231T144052Z_pa8-discipline-label-helper

Status: APPROVED
allow-destructive: Pre-production prototype; adds private.pa_discipline_label helper so ext_user views do not require qual schema grants.

## Summary
- Adds `SECURITY DEFINER` helper `private.pa_discipline_label(text)` and uses it in `api.pa_project_jobs`, `api.pa_documents`, and `api.pa_ship_approved_documents`.

## Rollback / Forward-Fix Strategy
Pre-production prototype; forward-fix or reset via `npm run db:reset -- --force`.

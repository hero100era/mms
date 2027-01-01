# Migration Review: 20261231T143931Z_pa8-pa9-fix-party-lookup

Status: APPROVED
allow-destructive: Pre-production prototype; fixes pa.project_party lookup in private.ext_can_read_ship and api.pa_comment_respond.

## Summary
- Removes reference to non-existent `pa.project.applicant_org_id` in `private.ext_can_read_ship` and `api.pa_comment_respond`, using `pa.project_party` directly.

## Rollback / Forward-Fix Strategy
Pre-production prototype; forward-fix or reset via `npm run db:reset -- --force`.

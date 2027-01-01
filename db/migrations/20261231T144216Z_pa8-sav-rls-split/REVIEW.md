# Migration Review: 20261231T144216Z_pa8-sav-rls-split

Status: APPROVED
allow-destructive: Pre-production prototype; splits sav_select policy into sav_staff_select and sav_ext_select so internal roles do not invoke ext_can_read_ship.

## Summary
- Splits `sav_select` on `pa.survey_attention_verification` into `sav_staff_select` and `sav_ext_select`.

## Rollback / Forward-Fix Strategy
Pre-production prototype; forward-fix or reset via `npm run db:reset -- --force`.

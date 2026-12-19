# Migration Review: `20261219T100508Z_continuous-survey-items`

allow-destructive: Replaces private.credit_ship_breakdown_items_for_job(uuid) with private.credit_ship_breakdown_items_for_job(uuid, uuid default null) (preserving backwards compatibility for single-argument callers) and recreates api.ship_breakdown_survey_items view to expose ce_eligible, equipment_cms_eligible, postponement_count, and last_credit_method columns.

## Checklist
- [x] Schema diff inspected and matches `db/src/`
- [x] Round-trip check (`db:plan`) passed cleanly
- [x] RLS enabled and policies/grants verified for `survey.job_continuous_survey_item`
- [x] Audit trail triggers attached to `survey.job_continuous_survey_item`
- [x] Regulatory guardrails (ESP/CHS block, CE confirmatory 90-day window, 3-month postponement cap) verified via pgTAP tests

## Rollback / Forward-Fix Strategy
- **Forward-fix (preferred):** All new table, column, view, and RPC additions are additive; any validation or workflow adjustments can be shipped via a forward-fix migration without data loss.
- **Rollback:** Drop `survey.job_continuous_survey_item`, drop the new columns on `fleet.ship_breakdown_survey_item` (`ce_eligible`, `postponement_count`, `last_credit_method`), and restore the prior definitions of `api.ship_breakdown_survey_items` and `private.credit_ship_breakdown_items_for_job(uuid)`.

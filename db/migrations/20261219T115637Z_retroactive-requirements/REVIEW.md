# Migration Review: Retroactive Requirements (ADR-0043)

allow-destructive: Revokes PUBLIC execute privileges on newly created private.* and api.* retroactive requirement functions (explicit role grants follow) and replaces private.report_completeness_issues, private.finding_comment_apply_close, and private.post_released_report to add Gate 7o and closure sync.

## Checklist
- [x] Schema diff inspected and matches `db/src/`
- [x] Round-trip check (`db:plan`) passed cleanly
- [x] RLS enabled and policies/grants verified for `core.retroactive_requirement`, `core.retroactive_requirement_condition`, `core.retroactive_requirement_certificate`, and `fleet.ship_retroactive_requirement`
- [x] Audit trail trigger attached to `fleet.ship_retroactive_requirement`
- [x] Four-eyes publish, DNF applicability evaluation, dynamic due-date computation, idempotent rollout, exemption/N/A workflow, release closure sync, and Gate 7o overdue check verified via pgTAP tests

## Rollback / Forward-Fix Strategy
- **Forward-fix (preferred):** All new tables, views, functions, and report gate checks are additive; any validation or workflow adjustments can be shipped via a forward-fix migration without data loss.
- **Rollback:** Drop `fleet.ship_retroactive_requirement`, `core.retroactive_requirement_certificate`, `core.retroactive_requirement_condition`, `core.retroactive_requirement`, the `api.*` and `private.*` retroactive requirement functions/views, and restore the prior definitions of `private.report_completeness_issues`, `private.finding_comment_apply_close`, and `private.post_released_report`.

# Migration Review — `20261211T114637Z_class-notation-lifecycle`

allow-destructive: Pre-production schema hardening per ADR-0037 — drops unused `core.notation_status_enum`, replaces multi-society `core.society_group_rendering` with single-society `core.notation_group_rendering`, removes `society_code` from `core.class_notation`, and rebuilds `fleet.ship_class_notation` with strict 5-state lifecycle constraints.

## Checklist
- [x] Verified `pre.sql`, `schema.sql`, and `nontx.sql` execute cleanly on baseline and round-trip against `db/src/**`.
- [x] Verified all new tables (`core.class_notation_parameter`, `core.class_notation_ship_type`, `core.class_notation_survey_requirement`, `core.notation_status_reason`, `core.notation_group_rendering`, `fleet.ship_class_notation_event`) have RLS policies, audit triggers, and grants.
- [x] Verified `api.*` views use `security_invoker = true`, `ext_user` cannot read `internal_note` or `iam.app_user` display names, and RPCs enforce role + authority + unit scope + 4-eyes SoD.
- [x] Verified safe deletion RPCs (`api.class_notation_delete`, `api.notation_group_rendering_delete`) block deletion when referenced by ships, compatibility rules, or supersession.

## Rollback / Forward-Fix Strategy
- **Forward-fix preferred:** Because this migration drops legacy unused enum/columns and introduces append-only `fleet.ship_class_notation_event`, any post-deploy defect should be resolved via a forward-fix migration rather than an in-place down-migration.
- **Emergency rollback:** Restore from the pre-migration database snapshot before re-enabling write traffic.

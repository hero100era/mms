# Migration Review: 20261210T140153Z_qual-workflow-four-eyes-and-catalog

allow-destructive: Replaces views (`api.activity_monitoring_records`, `api.qual_training_plans`, `api.qual_remedial_cases`) and `api.training_plan_create` signature to add four-eyes workflow columns (`pending_approval`, `recommended_by`, `exemption_requested_by`, `review_status`, `reinstatement_proposed_by`) and catalog admin RPCs. All table changes are strictly additive nullable/defaulted columns and widened CHECK constraints.

## Summary
- Enforces database-level four-eyes (Maker/Signer + Independent Approver) across Training Plan activation, Prior-RO Experience Credit (IACS PR 7 §5.5), Qualification Target Recommendation/Grant, 2-Year Activity Monitoring Review, and Remedial Case Reinstatement.
- Adds `api.qual_matrix_row_module_maps` view and curriculum administration RPCs (`api.training_module_dependency_upsert`/`delete`, `api.training_module_row_map_upsert`/`delete`, `api.training_path_preview`) to support `/admin/training-catalog`.

Rollback / Forward-Fix Strategy: Because all table alterations are additive columns and widened status CHECK constraints, forward-fix via a subsequent migration is preferred; reverting requires dropping the new workflow RPCs/view and restoring prior view definitions.

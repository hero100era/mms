# Migration Review: applicability-activate-cert-anchored

## Summary
- Refactors `api.ship_applicability_activate` to follow IMO HSSC (Res. A.1207(34)) and IACS UR Z7 best practices:
  - Anchors periodic survey cycles strictly to active `fleet.certificate` expiry dates via `private.ensure_ship_survey_cycle` and computes real `due_date`, `window_from`, `window_to`, and `schedule_status` via `private.survey_window`.
  - Never fabricates dummy `effective_date + 5y` cycles or `due_date = NULL` schedule rows for unissued certificates (returns `awaitingCertificate` count instead).
  - Skips cycle creation for permanent/non-periodic certificates (`TM`, `AFS`, `EE`, etc.).
  - Reconciles deltas on re-activation by deactivating un-ordered, un-commenced `fleet.survey_audit` obligations for evaluated certificates that are now `NOT_APPLICABLE` or `not_delegated`.

## Safety & Verification
- **Locking / Downtime**: Function replacement only (`create or replace function api.ship_applicability_activate`); zero table locks.
- **Security**: Preserves `security definer`, `set search_path = ''`, role guard (`int_coordinator`, `int_manager`), ship scope guard, and audit logging.

Status: REVIEWED
- **Rollback / Forward-Fix**: Re-apply the prior function definition of `api.ship_applicability_activate` in a forward-fix migration if needed.

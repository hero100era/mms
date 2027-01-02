# Migration Review: 20270102T050001Z_pa-projects-ext-visibility

- **Scope**: Extends `org_unit_ext_read` RLS policy on `core.org_unit` to include active `plan_approval_centre` units and updates `api.pa_projects` (`security_invoker = true`) to `left join core.org_unit`.
- **Rationale**: `pa.project.handling_unit_id` references a `plan_approval_centre` org unit. Under `security_invoker = true`, the prior inner join hid all Plan Approval projects from affiliated `ext_user` accounts.
- **Security**: Project-level isolation remains enforced by `pa.project` RLS (`private.pa_can_read_project`). Only active `plan_approval_centre` unit metadata (code/name) is exposed to `ext_user`, matching `station` and `regional_office`.
- **Lock & Safety**: Additive policy/view replacement only; no table rewrites, data mutations, or long-held locks.
- **Rollback / Forward-Fix Strategy**: Forward-fix by issuing a subsequent migration that restores `alter policy org_unit_ext_read on core.org_unit using (unit_type in ('station', 'regional_office') and active);` and recreates `api.pa_projects` with inner joins if reverting is ever required.

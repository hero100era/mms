# ADR-0007: tiered audit

- Status: accepted
- Date: 2026-10-30

## Context

Auditing every read would produce a large, low-value log and a privacy burden. Auditing too little would make regulated changes unattributable.

## Decision

Use two audit tiers:

- **Tier 1 (required before production):** authentication events, role and authority changes, regulated state transitions, and administrative actions (`audit_trail.change_log` + `audit_trail.event`). Tier 1 writes are transactional with the change (`tx_id xid8`) and record the actor as `iam.app_user.id`.
- **Tier 2 (cryptographic sealing, off-DB evidence, and reconciliation):** horizon sealing (`audit_trail.seal`), WORM export, off-DB log forwarding, and daily event reconciliation (detailed in ADR-0012 and ADR-0013). Read-access auditing was deferred/dropped rather than implemented.

Every audited write carries a transaction identifier from day one so Tier 2 can be correlated later without a schema change.

## Consequences

- Tier 1 is part of the same transaction as the change it records.
- Tier 2 is allowed to lag but must not lose the actor or correlation id.
- Retention and access to audit data need their own review.

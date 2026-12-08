# ADR-0024: Idempotency keys and stable domain error codes (R2.4, R3.4)

- Status: proposed
- Date: 2026-11-06

## Context

`docs/plans/README.md` (`R2.4`) asks for idempotency keys where external
retries are expected and stable domain error codes rather than human message
parsing. R3.4 asks for SQLSTATE conventions and controller mappings for
400/401/403/404/409/500.

Current state: the survey transition RPCs lock the workflow row
`FOR UPDATE`, enforce a state predicate (`where id = p_id and status = ...`), and verify `row_count = 1` (`workflow_conflict` / `40001`), while idempotency keys remain unimplemented in `db/src`. `packages/pgrst-client` (`src/client.ts`) supports forwarding `options.idempotencyKey` via the `Idempotency-Key` header, while `requestContext()` strips inbound `Idempotency-Key` headers.
For domain error codes, `apps/web/app/actions/errors.ts` implements `DomainErrorCode`, `SQLSTATE_TO_DOMAIN_CODE`, `classifyActionError`, and `toProblemDetails`, though a few residual `err.message?.includes(...)` checks remain in `actions/helpers.tsx`, `actions/identity/controller.tsx`, and `actions/uploads/shared.ts`.

## Decisions still required

1. **Key ownership.** Who generates the idempotency key (browser, BFF, or
   database), where it is stored, how long it is retained, and which replay
   returns the original result rather than a conflict. A `core.idempotency_key`
   table or per-workflow column are the candidates.
2. **SQLSTATE convention.** A table of domain codes → SQLSTATE (e.g.
   `invalid_state` → 22023, `conflict` → 40001/23505, `insufficient_authority`
   → 42501) and a rule that PostgREST surfaces a machine-readable `code` field.
   Controllers must stop parsing message text.
3. **Header policy.** Whether inbound `Idempotency-Key` remains a stripped
   BFF-owned header (current) or becomes a trusted, validated value. The current
   strip is deliberate; changing it needs a threat-model review.

## What is implemented without this ADR

R2.4's unambiguous half is already done independently of idempotency: each
transition `UPDATE` gets a `where id = p_id and status = <expected>` predicate
and a `GET DIAGNOSTICS` / exactly-one-row check. Those changes introduce no new
convention and are covered by pgTAP tests. Idempotency keys and error-code
mapping remain open until this ADR is approved.

## Review

Requires ADR approval and a security review for any change to `SECURITY DEFINER`
transition RPCs.

# ADR-0006: schema boundaries

- Status: accepted
- Date: 2026-10-30

## Context

A single shared schema would let unrelated modules couple through tables, grants and functions. The plan needs schemas that follow domain ownership, access boundaries and lifecycle rather than one schema per table.

## Decision

Create one schema per **domain, access boundary or lifecycle**, not one schema for the whole application. Each schema has an owning module and an explicit public surface:

- Tables stay private to the schema for mutations; writes go through `SECURITY DEFINER` `api` (or `auth`) functions rather than direct DML.
- Because `api` views are `security_invoker = true`, read access grants `USAGE` on domain schemas (`core`, `party`, `fleet`, `survey`, `qual`, `iam`) and RLS-protected `SELECT` privileges on the underlying tables to capability roles, while `api` views remain the external PostgREST contract.
- The `auth` schema is reserved for the gateway session and credential functions.
- Technical audit tables (`change_log`, `event`, `seal`, reconciliation, retention) live in `audit_trail`; `audit` is reserved for future Maritime Company Audit domain tables.
- A schema change that adds a cross-schema dependency needs an ADR or an explicit note in the migration.

## Consequences

- Grants, policies and RLS are scoped to a small surface.
- Module ownership is visible in the schema name.
- Cross-module queries need an explicit interface rather than an ad hoc join.

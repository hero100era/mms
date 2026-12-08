# ADR-0009: two scoping patterns

- Status: accepted
- Date: 2026-10-30

## Context

Some records belong to the office or location that owns them. Others are routed work items that move between handling units while their originating location stays fixed. Using one column for both makes scope checks ambiguous.

## Decision

Use explicit scoping columns according to the domain record's ownership vs. routing semantics:

- `office_unit_id` — the owning/servicing office (`survey.survey_request`, `survey.job`). Note: in the current implementation, `api.survey_request_transfer` updates `office_unit_id` directly on `survey.survey_request` when re-routing a submitted request to a new station.
- `responsible_office_unit_id` — the default managing station/regional office on master entities (`party.organization`, `fleet.ship`).
- `handling_unit_id` — used on `core.routing_rule` to route work types to target handling units, resolved alongside org coverage by `private.my_handling_offices()`.

## Consequences

- Location scope and work routing are independent.
- Moving work does not silently change ownership.
- Every policy and view must name the scoping column it relies on.

# Migration Review: 20261229T065509Z_rina-2026-class-notations-and-construction-marks

allow-destructive: Drop and recreate views api.notation_suspension_candidates and api.ship_class_notations and old function overloads in the same transaction to add optional p_construction_mark / p_supports_construction_mark parameters for RINA 2026 per-notation construction marks. No table data is dropped.

## Summary
- Adds `core.class_notation.supports_construction_mark` (`boolean not null default false`) for RINA Pt A, Ch 1, Sec 2 §3 & Table 3 footnote `(1)` notations.
- Adds `fleet.ship_class_notation.construction_mark` (`varchar(10)` constrained to `'✠'`, `'✠·'`, `'●'`).
- Extends `private.render_notation_token` to accept optional `p_construction_mark` and cleanly strip unpopulated optional `{param_key}` placeholders.
- Updates `api.class_notations`, `api.ship_class_notations`, `api.notation_suspension_candidates`, `api.ship_notation_request`, `api.ship_notation_preview_string`, `api.ship_notation_bulk_transfer`, and `api.class_notation_upsert`.

## Checklist
- [x] Verified no data loss; all column additions are nullable or defaulted.
- [x] Verified `pre.sql` drops only dependent views recreated in `schema.sql` within the same transaction.
- [x] Verified grants and RLS policies remain intact.

## Rollback / Forward-Fix Strategy
Forward-fix: revert the new columns/parameters by issuing a follow-up migration restoring the 5-arg `private.render_notation_token` signature and dropping `construction_mark` / `supports_construction_mark` if ever required.

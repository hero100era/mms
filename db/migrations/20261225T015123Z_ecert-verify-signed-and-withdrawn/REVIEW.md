# Migration Review — `20261225T015123Z_ecert-verify-signed-and-withdrawn`

## Summary
1. **Require signed PDF digest for public UTN verification (`api.certificate_verify_public`, EC-12)**: Both the `fleet.certificate` and `survey.certificate_line` branches now require `pdf_sha256 IS NOT NULL` (and `signed_at IS NOT NULL` for lines) so a UTN allocated by an incomplete/failed issuance attempt cannot verify as an issued certificate.
2. **Explicit withdrawn/superseded status for onboard-issued lines (`api.certificate_verify_public`, EC-17)**: Removed the `line_status = 'active'` filter on the `survey.certificate_line` branch so withdrawn or superseded signed lines return `found: true, isValid: false` with `statusLabel: 'Withdrawn'` or `'Superseded'` (and `supersededByUtn` when superseded) instead of returning `found: false`.

## Rollback / Forward-Fix Strategy
- **Forward-fix**: Pure `CREATE OR REPLACE FUNCTION` on `api.certificate_verify_public`; any defect can be corrected in place via a forward-fix migration with zero downtime or table locks.
- **Rollback**: Restore the previous `api.certificate_verify_public` definition from `20261224T141006Z_ecert-storage-and-review-fixes/schema.sql`.

CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS organization_imo_company_uk ON party.organization (imo_company_number) WHERE (imo_company_number IS NOT NULL) AND (status = 'active'::text);

CREATE INDEX CONCURRENTLY IF NOT EXISTS org_membership_org_active_ix ON iam.org_membership (org_id, member_role) WHERE (revoked_at IS NULL);

CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS org_membership_primary_contact_uk ON iam.org_membership (org_id) WHERE (is_primary_contact AND (revoked_at IS NULL));

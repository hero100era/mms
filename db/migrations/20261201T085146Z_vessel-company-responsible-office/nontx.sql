CREATE INDEX CONCURRENTLY IF NOT EXISTS organization_responsible_office_ix ON party.organization (responsible_office_unit_id);

CREATE INDEX CONCURRENTLY IF NOT EXISTS ship_responsible_office_ix ON fleet.ship (responsible_office_unit_id);

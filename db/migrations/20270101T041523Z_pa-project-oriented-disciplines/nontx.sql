CREATE INDEX CONCURRENTLY IF NOT EXISTS document_primary_discipline_ix ON pa.document (primary_discipline_id);

CREATE INDEX CONCURRENTLY IF NOT EXISTS letter_discipline_ix ON pa.letter (discipline_id);

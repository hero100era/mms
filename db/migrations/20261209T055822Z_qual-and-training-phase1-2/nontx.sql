CREATE INDEX CONCURRENTLY IF NOT EXISTS qualification_category_ix ON qual.qualification (category);

CREATE INDEX CONCURRENTLY IF NOT EXISTS staff_qualification_status_ix ON qual.staff_qualification (status);

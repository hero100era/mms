CREATE INDEX CONCURRENTLY IF NOT EXISTS ship_yard_hull_no_ix ON fleet.ship (yard_hull_no) WHERE (yard_hull_no IS NOT NULL);

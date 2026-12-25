-- Drop dependent read view before dropping unused 4-eyes columns on fleet.ship_applicability_assessment
-- (recreated without those columns in schema.sql).
drop view if exists api.ship_applicability_assessments;

-- Normalize any legacy in-flight 'submitted' or 'approved' rows to 'evaluated'
-- before narrowing ship_app_assess_status_ck in schema.sql.
update fleet.ship_applicability_assessment
   set status = 'evaluated'
 where status in ('submitted', 'approved');

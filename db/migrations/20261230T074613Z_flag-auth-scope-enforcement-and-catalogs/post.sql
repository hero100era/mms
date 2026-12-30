-- Idempotent backfill: Class (CL, REFCS) and voluntary ISO management system certificates
-- are not Flag State statutory delegations.
update core.certificate_type
   set is_statutory = false
 where code in ('CL', 'REFCS', 'ISO9001', 'ISO14001', 'ISO45001', 'ISO50001')
   and is_statutory is true;

-- Pre-migration: decouple fleet.ship_class_notation.status from core.notation_status_enum
-- and drop dependent api.ship_class_notations view so pgschema can drop the enum and
-- rebuild the table/view cleanly in a single atomic migration.
drop view if exists api.ship_class_notations;

alter table fleet.ship_class_notation
  alter column status drop default,
  alter column status type text using (
    case status::text
      when 'pending' then 'requested'
      when 'reinstated' then 'active'
      when 'expired' then 'withdrawn'
      when 'conditional' then 'active'
      else status::text
    end
  ),
  alter column status set default 'requested';

-- Clean up any legacy 'supersedes' rows before compatibility_type_enum is rebuilt
delete from core.notation_compatibility where compatibility_type::text = 'supersedes';

-- Drop legacy unique index that referenced removed society_code column
drop index if exists fleet.ship_class_notation_current_uk;

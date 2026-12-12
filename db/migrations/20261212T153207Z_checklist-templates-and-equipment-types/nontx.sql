CREATE INDEX CONCURRENTLY IF NOT EXISTS checklist_item_equipment_type_ix ON core.checklist_item (target_equipment_type) WHERE (target_equipment_type IS NOT NULL);

CREATE INDEX CONCURRENTLY IF NOT EXISTS checklist_item_space_type_ix ON core.checklist_item (target_space_type) WHERE (target_space_type IS NOT NULL);

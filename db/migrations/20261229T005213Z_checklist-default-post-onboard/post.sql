-- Idempotent backfill: align draft checklist template sections and items with the new post-onboard ('after_approval') default stage.
-- Published/retired template versions are immutable by design, and existing survey.checklist_entry rows are intentionally left untouched.
do $$
begin
  perform private.set_change_context('Set draft checklist template sections and items default stage to post-onboard (after_approval)');

  update core.checklist_section cs
     set default_completion_stage = 'after_approval'
    from core.checklist_template_version v
   where v.id = cs.template_version_id
     and v.status = 'draft'
     and cs.default_completion_stage <> 'after_approval';

  update core.checklist_item ci
     set completion_stage = 'after_approval'
    from core.checklist_section cs
    join core.checklist_template_version v on v.id = cs.template_version_id
   where cs.id = ci.section_id
     and v.status = 'draft'
     and ci.completion_stage <> 'after_approval';
end $$;

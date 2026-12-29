-- Idempotent seed sync for RI (Reissued), REG (Registered), and FLAG (Flag Administration)
insert into core.certificate_action (code, name) values
  ('RI', 'Reissued'),
  ('REG', 'Registered')
on conflict (code) do update set name = excluded.name;

insert into core.classification_society (code, name, is_iacs_member, is_qscs_compliant, is_own_society) values
  ('FLAG', 'Flag Administration', false, false, false)
on conflict (code) do update
  set name = excluded.name,
      is_iacs_member = excluded.is_iacs_member,
      is_qscs_compliant = excluded.is_qscs_compliant,
      is_own_society = excluded.is_own_society;

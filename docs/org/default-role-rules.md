# Default role rules

Source: implementation plan §7.5. `iam.default_role_rule` seeds this table; a test
compares the seed against these rows. `int_plan` and `int_mts` rows are deferred to
H-16/H-15 because those roles do not exist yet.

| Unit type | Family | Grade | Role | Scope |
|---|---|---|---|---|
| *any* | *any* | 0–8 | `int_viewer` | own_unit |
| station | survey | 1–3 | `int_surveyor` | own_unit |
| station | survey | 4 | `int_surveyor` | parent_unit |
| station | audit | 2–3 | `int_auditor` | own_unit |
| station | audit | 4 | `int_auditor` | parent_unit |
| station | management | 4–5 | `int_manager` | own_unit |
| station | office_admin | 2–6 | `int_coordinator` | own_unit |
| regional_office | management | 4–8 | `int_manager` | own_unit |
| regional_office | office_admin | 2–6 | `int_coordinator` | own_unit |
| plan_approval_centre | management | 4–6 | `int_manager` | own_unit |
| plan_approval_centre | office_admin | 2–4 | `int_coordinator` | own_unit |
| mts_centre | management | 4–6 | `int_manager` | own_unit |
| ho_department | compliance | 2–8 | `int_compliance` | global |
| ho_department | management | 2–8 | `int_compliance` | global |
| *any* | hr | 2–6 | `int_hr` | own_unit |
| *any* | finance | 2–6 | `int_finance` | own_unit |
| head_office | management | 6–8 | `int_manager` | global |

## Authority rules

Source: implementation plan §7.6. Only roles created in F-02 are seeded.

| Action | Role | Family | Unit type | Min grade | Limit | Qualification |
|---|---|---|---|---|---|---|
| `survey.request.triage` | `int_coordinator` | office_admin | station | 2 | — | no |
| `survey.request.triage` | `int_coordinator` | office_admin | regional_office | 2 | — | no |
| `survey.request.triage` | `int_manager` | — | station | 4 | — | no |
| `survey.request.triage` | `int_manager` | — | regional_office | 4 | — | no |
| `survey.job.assign` | `int_manager` | — | station | 4 | — | no |
| `survey.job.assign` | `int_manager` | — | regional_office | 4 | — | no |
| `survey.job.assign` | `int_coordinator` | office_admin | station | 2 | — | no |
| `survey.job.assign` | `int_coordinator` | office_admin | regional_office | 2 | — | no |
| `survey.job.assign` | `int_manager` | — | plan_approval_centre | 4 | — | no |
| `survey.job.assign` | `int_manager` | — | mts_centre | 4 | — | no |
| `survey.job.review` | `int_surveyor` | survey | — | 3 | — | no |
| `survey.job.review` | `int_auditor` | audit | — | 3 | — | no |
| `survey.job.review` | `int_manager` | — | — | 4 | — | no |
| `manual_support.execute` | `int_coordinator` | — | — | 2 | — | no |
| `manual_support.execute` | `int_surveyor` | — | — | 2 | — | no |
| `manual_support.execute` | `int_auditor` | — | — | 2 | — | no |
| `manual_support.execute` | `int_manager` | — | — | 4 | — | no |
| `manual_support.approve` | `int_coordinator` | — | — | 3 | — | no |
| `manual_support.approve` | `int_surveyor` | — | — | 3 | — | no |
| `manual_support.approve` | `int_auditor` | — | — | 3 | — | no |
| `manual_support.approve` | `int_manager` | — | — | 4 | — | no |
| `survey.deficiency.postpone` | `int_surveyor` | — | — | 3 | — | no |
| `survey.deficiency.postpone` | `int_auditor` | — | — | 3 | — | no |
| `survey.deficiency.postpone` | `int_manager` | — | — | 4 | — | no |
| `survey.deficiency.close` | `int_surveyor` | — | — | 2 | — | no |
| `survey.deficiency.close` | `int_auditor` | — | — | 2 | — | no |
| `survey.deficiency.close` | `int_manager` | — | — | 4 | — | no |
| `pa.project.manage` | `int_coordinator` | — | plan_approval_centre | 2 | — | no |
| `pa.project.manage` | `int_manager` | — | plan_approval_centre | 4 | — | no |
| `pac.job.assign` | `int_manager` | — | plan_approval_centre | 4 | — | no |
| `pac.job.assign` | `int_coordinator` | — | plan_approval_centre | 2 | — | no |
| `pac.job.review` | `int_surveyor` | — | plan_approval_centre | 3 | — | no |
| `pac.job.review` | `int_manager` | — | plan_approval_centre | 4 | — | no |
| `survey.report.prepare` | `int_surveyor` | survey | — | 1 | — | no |
| `survey.report.prepare` | `int_auditor` | audit | — | 1 | — | no |
| `survey.report.prepare` | `int_manager` | — | — | 4 | — | no |
| `survey.report.amend` | `int_surveyor` | survey | — | 2 | — | no |
| `survey.report.amend` | `int_auditor` | audit | — | 2 | — | no |
| `survey.report.amend` | `int_manager` | — | — | 4 | — | no |
| `survey.report.void` | `int_manager` | — | — | 4 | — | no |
| `survey.report.void` | `int_compliance` | compliance | — | 3 | — | no |
| `core.checklist_template.manage` | `int_manager` | — | — | 4 | — | no |
| `core.checklist_template.manage` | `int_compliance` | compliance | — | 3 | — | no |
| `core.checklist_template.manage` | `int_sysadmin` | — | — | 1 | — | no |
| `survey.report.release` | `int_surveyor` | survey | — | 2 | — | yes |
| `survey.report.release` | `int_manager` | — | — | 4 | — | yes |
| `audit_trail.report.release` | `int_manager` | — | — | 4 | — | yes |
| `pa.letter.prepare` | `int_surveyor` | — | `plan_approval_centre` | 2 | — | no |
| `pa.letter.prepare` | `int_coordinator` | — | `plan_approval_centre` | 2 | — | no |
| `pa.letter.prepare` | `int_manager` | — | `plan_approval_centre` | 4 | — | no |
| `pa.survey_attention.verify` | `int_surveyor` | `survey` | — | 2 | — | no |
| `pa.survey_attention.verify` | `int_manager` | — | — | 4 | — | no |
| `pa.survey_attention.verify` | `int_compliance` | `compliance` | — | 3 | — | no |
| `survey.report.countersign` | `int_surveyor` | survey | station | 3 | — | yes |
| `audit_trail.report.release` | `int_auditor` | audit | station | 2 | — | yes |
| `compliance.finding.raise` | `int_compliance` | compliance | ho_department | 2 | — | no |
| `compliance.record.hold` | `int_compliance` | compliance | ho_department | 3 | — | no |
| `billing.credit_note.approve` | `int_finance` | finance | — | 4 | 10,000 USD | no |
| `billing.credit_note.approve` | `int_finance` | finance | — | 6 | unlimited | no |
| `hr.position.set` | `int_hr` | hr | — | 3 | — | no |
| `qual.grant` | `int_hr` | hr | — | 3 | — | no |
| `qual.grant` | `int_compliance` | compliance | — | 3 | — | no |
| `qual.revoke` | `int_hr` | hr | — | 3 | — | no |
| `qual.revoke` | `int_compliance` | compliance | — | 3 | — | no |
| `qual.matrix.save` | `int_hr` | hr | — | 2 | — | no |
| `qual.matrix.save` | `int_training` | — | — | 2 | — | no |
| `qual.matrix.save` | `int_compliance` | compliance | — | 2 | — | no |
| `qual.training.grant` | `int_training` | — | — | 2 | — | no |
| `qual.training.grant` | `int_compliance` | compliance | — | 2 | — | no |
| `qual.remedial.manage` | `int_training` | — | — | 2 | — | no |
| `qual.remedial.manage` | `int_compliance` | compliance | — | 2 | — | no |
| `qual.training.plan.manage` | `int_training` | — | — | 2 | — | no |
| `qual.training.plan.manage` | `int_compliance` | compliance | — | 2 | — | no |
| `qual.training.plan.manage` | `int_manager` | — | — | 2 | — | no |
| `qual.catalog.manage` | `int_hr` | hr | — | 2 | — | no |
| `qual.catalog.manage` | `int_training` | — | — | 2 | — | no |
| `qual.catalog.manage` | `int_compliance` | compliance | — | 2 | — | no |
| `qual.curriculum.manage` | `int_training` | — | — | 2 | — | no |
| `qual.curriculum.manage` | `int_compliance` | compliance | — | 2 | — | no |
| `iam.external_user.create` | `int_coordinator` | office_admin | — | 2 | — | no |
| `audit_trail.trail.read` | `int_compliance` | — | — | 2 | — | no |
| `audit_trail.trail.read` | `int_manager` | — | — | 4 | — | no |
| `plan.submission.reroute` | `int_manager` | — | plan_approval_centre | 4 | — | no |
| `org.unit.create` | `int_coordinator` | — | regional_office | 3 | — | no |
| `org.unit.create` | `int_manager` | — | regional_office | 3 | — | no |
| `org.unit.close` | `int_manager` | — | regional_office | 4 | — | no |
| `org.unit.alias.manage` | `int_coordinator` | — | — | 2 | — | no |
| `org.unit.alias.manage` | `int_manager` | — | — | 2 | — | no |
| `fleet.ship.create` | `int_surveyor` | — | — | 2 | — | no |
| `fleet.ship.create` | `int_auditor` | — | — | 2 | — | no |
| `fleet.ship.create` | `int_coordinator` | — | — | 2 | — | no |
| `fleet.ship.create` | `int_manager` | — | — | 4 | — | no |
| `fleet.ship.newbuilding.register` | `int_coordinator` | — | — | 2 | — | no |
| `fleet.ship.newbuilding.register` | `int_manager` | — | — | 4 | — | no |
| `fleet.ship.responsible_office.set` | `int_surveyor` | — | — | 2 | — | no |
| `fleet.ship.responsible_office.set` | `int_auditor` | — | — | 2 | — | no |
| `fleet.ship.responsible_office.set` | `int_coordinator` | — | — | 2 | — | no |
| `fleet.ship.responsible_office.set` | `int_manager` | — | — | 4 | — | no |
| `fleet.ship.classification_society.set` | `int_surveyor` | — | — | 2 | — | no |
| `fleet.ship.classification_society.set` | `int_auditor` | — | — | 2 | — | no |
| `fleet.ship.classification_society.set` | `int_coordinator` | — | — | 2 | — | no |
| `fleet.ship.classification_society.set` | `int_manager` | — | — | 4 | — | no |
| `fleet.survey_audit.create` | `int_surveyor` | — | — | 2 | — | no |
| `fleet.survey_audit.create` | `int_auditor` | — | — | 2 | — | no |
| `fleet.survey_audit.create` | `int_coordinator` | — | — | 2 | — | no |
| `fleet.survey_audit.create` | `int_manager` | — | — | 4 | — | no |
| `fleet.survey_extension.grant` | `int_manager` | — | — | 4 | — | no |
| `fleet.survey_extension.grant` | `int_compliance` | — | — | 4 | — | no |
| `certificate.issue` | `int_surveyor` | — | — | 2 | — | no |
| `certificate.issue` | `int_auditor` | — | — | 2 | — | no |
| `certificate.issue` | `int_coordinator` | — | — | 2 | — | no |
| `certificate.issue` | `int_manager` | — | — | 4 | — | no |
| `party.organization.responsible_office.set` | `int_surveyor` | — | — | 2 | — | no |
| `party.organization.responsible_office.set` | `int_auditor` | — | — | 2 | — | no |
| `party.organization.responsible_office.set` | `int_coordinator` | — | — | 2 | — | no |
| `party.organization.responsible_office.set` | `int_manager` | — | — | 4 | — | no |
| `party.organization.create` | `int_surveyor` | — | — | 2 | — | no |
| `party.organization.create` | `int_auditor` | — | — | 2 | — | no |
| `party.organization.create` | `int_coordinator` | — | — | 2 | — | no |
| `party.organization.create` | `int_manager` | — | — | 4 | — | no |
| `party.organization.update` | `int_surveyor` | — | — | 2 | — | no |
| `party.organization.update` | `int_auditor` | — | — | 2 | — | no |
| `party.organization.update` | `int_coordinator` | — | — | 2 | — | no |
| `party.organization.update` | `int_manager` | — | — | 4 | — | no |
| `fleet.ship.notation.request` | `int_surveyor` | — | — | 2 | — | no |
| `fleet.ship.notation.request` | `int_coordinator` | — | — | 2 | — | no |
| `fleet.ship.notation.request` | `int_manager` | — | — | 4 | — | no |
| `fleet.ship.notation.assign` | `int_surveyor` | — | — | 2 | — | no |
| `fleet.ship.notation.assign` | `int_manager` | — | — | 4 | — | no |
| `fleet.ship.notation.suspend` | `int_surveyor` | — | — | 2 | — | no |
| `fleet.ship.notation.suspend` | `int_manager` | — | — | 4 | — | no |
| `fleet.ship.notation.suspend` | `int_compliance` | — | — | 2 | — | no |
| `fleet.ship.notation.reinstate` | `int_surveyor` | — | — | 2 | — | no |
| `fleet.ship.notation.reinstate` | `int_manager` | — | — | 4 | — | no |
| `fleet.ship.notation.withdraw` | `int_manager` | — | — | 4 | — | no |
| `fleet.ship.notation.withdraw` | `int_compliance` | — | — | 2 | — | no |
| `core.breakdown_template.manage` | `int_manager` | — | — | 4 | — | no |
| `core.breakdown_template.manage` | `int_compliance` | — | — | 2 | — | no |
| `core.breakdown_template.manage` | `int_sysadmin` | — | — | 1 | — | no |
| `fleet.ship.breakdown.instantiate` | `int_surveyor` | — | — | 2 | — | no |
| `fleet.ship.breakdown.instantiate` | `int_coordinator` | — | — | 2 | — | no |
| `fleet.ship.breakdown.instantiate` | `int_manager` | — | — | 4 | — | no |
| `fleet.ship.breakdown.edit` | `int_surveyor` | — | — | 2 | — | no |
| `fleet.ship.breakdown.edit` | `int_coordinator` | — | — | 2 | — | no |
| `fleet.ship.breakdown.edit` | `int_manager` | — | — | 4 | — | no |
| `fleet.ship.breakdown.remove` | `int_manager` | — | — | 4 | — | no |
| `fleet.ship.breakdown.remove` | `int_compliance` | — | — | 2 | — | no |
| `fleet.ship.breakdown.condition.record` | `int_surveyor` | — | — | 2 | — | no |
| `fleet.ship.breakdown.condition.record` | `int_manager` | — | — | 4 | — | no |
| `core.class_notation.manage` | `int_manager` | — | — | 4 | — | no |
| `core.class_notation.manage` | `int_compliance` | — | — | 2 | — | no |
| `core.class_notation.manage` | `int_sysadmin` | — | — | 1 | — | no |

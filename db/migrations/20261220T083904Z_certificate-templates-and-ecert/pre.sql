-- Drop view referencing fleet.certificate.certificate_template_code before widening varchar(10) -> varchar(32).
drop view if exists api.ship_certificates;

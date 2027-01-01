-- Clean up retired PAC job retention policy and authority rule rows on existing databases.
delete from audit_trail.table_retention_policy
 where schema_name = 'pa' and table_name = 'project_job';

delete from iam.authority_rule
 where action_code in ('pac.job.assign', 'pac.job.review');

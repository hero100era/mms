-- ===== schema: audit_trail  (pgschema 1.14.1) =====

set local search_path = audit_trail;

ALTER TABLE seal_verification DROP CONSTRAINT seal_verification_seal_id_fkey;

ALTER TABLE audit_trail.seal_verification
ADD CONSTRAINT seal_verification_seal_id_fkey FOREIGN KEY (seal_id) REFERENCES audit_trail.seal (id) ON DELETE CASCADE NOT VALID;

ALTER TABLE audit_trail.seal_verification VALIDATE CONSTRAINT seal_verification_seal_id_fkey;

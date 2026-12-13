-- Remove non-application table privileges from public API roles on
-- existing public tables and from future postgres-owned public tables.
-- Preserve SELECT, INSERT, UPDATE, DELETE and sequence privileges.

BEGIN;

DO $migration$
DECLARE
  target_table record;
BEGIN
  FOR target_table IN
    SELECT n.nspname, c.relname
    FROM pg_class AS c
    JOIN pg_namespace AS n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind IN ('r', 'p')
  LOOP
    EXECUTE format(
      'REVOKE TRUNCATE, REFERENCES, TRIGGER, MAINTAIN ON TABLE %I.%I FROM anon, authenticated',
      target_table.nspname,
      target_table.relname
    );
  END LOOP;
END;
$migration$;

ALTER DEFAULT PRIVILEGES
FOR ROLE postgres
IN SCHEMA public
REVOKE TRUNCATE, REFERENCES, TRIGGER, MAINTAIN
ON TABLES
FROM anon, authenticated;

COMMIT;

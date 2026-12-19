-- Runtime login for the D&D companion (DndMcpAICsharpFun). Non-owner, so row-level security applies.
-- Idempotent. Run as the pcc superuser against the dnd database:
--   psql -v ON_ERROR_STOP=1 -v app_password="$DND_APP_PASSWORD" -d dnd -f dnd-app-role.sql
-- DO blocks cannot see psql variables, so the statements are built with format() and run with \gexec.
-- Table privileges are granted by the app's own migration, not here.
SELECT format('CREATE ROLE dnd_app LOGIN PASSWORD %L NOSUPERUSER NOBYPASSRLS NOCREATEDB NOCREATEROLE', :'app_password')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'dnd_app') \gexec
-- An existing role keeps its password (in dev it is set to the companion's own Postgres password); only the flags are enforced.
ALTER ROLE dnd_app LOGIN NOSUPERUSER NOBYPASSRLS NOCREATEDB NOCREATEROLE;
GRANT CONNECT ON DATABASE dnd TO dnd_app;

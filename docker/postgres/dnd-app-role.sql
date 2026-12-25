-- Runtime login for the D&D companion (DndMcpAICsharpFun). Non-owner, so row-level security applies.
-- Idempotent. Run as the pcc superuser against the dnd database:
--   psql -v ON_ERROR_STOP=1 -v app_password="$PGPASSWORD" -d dnd -f dnd-app-role.sql
-- DO blocks cannot see psql variables, so the statements are built with format() and run with \gexec.
-- Table privileges are granted by the app's own migration, not here.
SELECT format('CREATE ROLE dnd_app LOGIN PASSWORD %L NOSUPERUSER NOBYPASSRLS NOCREATEDB NOCREATEROLE', :'app_password')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'dnd_app') \gexec
-- An existing role keeps its password (in dev it is set to the companion's own Postgres password); only the flags are enforced.
ALTER ROLE dnd_app LOGIN NOSUPERUSER NOBYPASSRLS NOCREATEDB NOCREATEROLE;
-- A transaction that nobody continues keeps its locks: end it after 20 seconds.
ALTER ROLE dnd_app SET idle_in_transaction_session_timeout = '20s';
-- The role must not belong to any group role (the app refuses to start otherwise): drop every membership.
SELECT format('REVOKE %I FROM dnd_app', r.rolname) FROM pg_auth_members m JOIN pg_roles r ON r.oid = m.roleid JOIN pg_roles u ON u.oid = m.member WHERE u.rolname = 'dnd_app' \gexec
GRANT CONNECT ON DATABASE dnd TO dnd_app;
-- Lets the owner login see the slowest queries of this database (the library is preloaded in compose.yaml).
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;

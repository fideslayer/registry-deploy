-- Database bootstrap, run by the Cloud Run job as the admin login, connected to the registry database.
-- It is safe to run again. psql runs it in one transaction.
\getenv runtime_password RUNTIME_PASSWORD

-- Create the runtime role in SQL. Cloud SQL puts a user created by its API in cloudsqlsuperuser.
SELECT format('CREATE ROLE %I LOGIN NOCREATEDB NOCREATEROLE', :'runtime_role')
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = :'runtime_role') \gexec
ALTER ROLE :"runtime_role" PASSWORD :'runtime_password';

-- The admin needs SET ROLE to hand over ownership, and keeps access to the tables it gives away.
GRANT :"runtime_role" TO CURRENT_USER WITH INHERIT TRUE, SET TRUE;
ALTER DATABASE :"DBNAME" OWNER TO :"runtime_role";

-- An earlier deployment ran the registry as the admin, so the admin owns its tables.
REASSIGN OWNED BY CURRENT_USER TO :"runtime_role";

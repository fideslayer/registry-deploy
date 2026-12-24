-- Database bootstrap, run by bootstrap.sh as the admin login, connected to the registry database.
-- It is safe to run again. psql runs it in one transaction.

-- Create the runtime role in SQL. Cloud SQL puts a user created by its API in cloudsqlsuperuser.
SELECT format('CREATE ROLE %I LOGIN NOCREATEDB NOCREATEROLE', :'runtime_role')
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = :'runtime_role') \gexec
-- psql reads the password twice from stdin and sends only its hash, so the server log never holds it.
\password :runtime_role

-- The admin needs SET ROLE to hand over ownership, and keeps access to the tables it gives away.
GRANT :"runtime_role" TO CURRENT_USER WITH INHERIT TRUE, SET TRUE;
ALTER DATABASE :"DBNAME" OWNER TO :"runtime_role";
-- The migrations create their tables here. Do not rely on who owns the schema.
GRANT USAGE, CREATE ON SCHEMA public TO :"runtime_role";

-- An earlier deployment ran the registry as the admin, so the admin owns its tables.
REASSIGN OWNED BY CURRENT_USER TO :"runtime_role";

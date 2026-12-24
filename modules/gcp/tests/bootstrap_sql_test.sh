#!/usr/bin/env bash
# Runs bootstrap.sql against a temporary local PostgreSQL that copies the Cloud SQL roles.
# Needs PostgreSQL 16 or later and a user other than root. Set PG_BIN if initdb is not on PATH.
set -euo pipefail

sql="$(cd "$(dirname "$0")/.." && pwd)/bootstrap.sql"
bin="${PG_BIN:-$(dirname "$(command -v initdb)")}"
dir="$(mktemp -d)"
trap '"$bin/pg_ctl" -D "$dir/data" -m immediate stop >/dev/null 2>&1 || true; rm -r "$dir"' EXIT
"$bin/initdb" -D "$dir/data" -U postgres -A trust >/dev/null
"$bin/pg_ctl" -D "$dir/data" -o "-k $dir -c listen_addresses=" -l "$dir/log" -w start >/dev/null

# query USER SQL
query() { "$bin/psql" -X -h "$dir" -U "$1" -d fideslayer_registry -v ON_ERROR_STOP=1 -Atc "$2"; }
bootstrap() {
  RUNTIME_PASSWORD="$1" "$bin/psql" -X -q -h "$dir" -U fideslayer_api -d fideslayer_registry \
    -v ON_ERROR_STOP=1 -v runtime_role=fideslayer_runtime --single-transaction <"$sql"
}
expect() { [ "$2" = "$3" ] || { echo "FAIL $1: got '$2', want '$3'" >&2; exit 1; }; }

"$bin/psql" -X -q -h "$dir" -U postgres -d postgres -v ON_ERROR_STOP=1 <<'SQL'
CREATE ROLE cloudsqlsuperuser NOLOGIN CREATEDB CREATEROLE;
CREATE ROLE fideslayer_api LOGIN CREATEDB CREATEROLE IN ROLE cloudsqlsuperuser;
CREATE DATABASE fideslayer_registry OWNER cloudsqlsuperuser;
SQL
# An earlier deployment: the admin ran the migrations.
query fideslayer_api "CREATE EXTENSION citext; CREATE TABLE old_data (id serial, name citext); INSERT INTO old_data (name) VALUES ('a')" >/dev/null

bootstrap first-password
bootstrap second-password

expect "role attributes" "$(query postgres "SELECT rolcanlogin, rolsuper, rolcreatedb, rolcreaterole FROM pg_roles WHERE rolname = 'fideslayer_runtime'")" "t|f|f|f"
expect "no cloudsqlsuperuser" "$(query postgres "SELECT pg_has_role('fideslayer_runtime', 'cloudsqlsuperuser', 'member')")" "f"
expect "database owner" "$(query postgres "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname = current_database()")" "fideslayer_runtime"
expect "old table owner" "$(query postgres "SELECT tableowner FROM pg_tables WHERE tablename = 'old_data'")" "fideslayer_runtime"
query fideslayer_runtime "ALTER TABLE old_data ADD COLUMN added int; INSERT INTO old_data (name) VALUES ('b'); CREATE TABLE new_data (id int)" >/dev/null
# The old registry revision still connects as the admin until the new one takes over.
expect "admin still reads" "$(query fideslayer_api "SELECT count(*) FROM old_data")" "2"
expect "password set" "$(query postgres "SELECT rolpassword LIKE 'SCRAM-SHA-256%' FROM pg_authid WHERE rolname = 'fideslayer_runtime'")" "t"
echo "bootstrap.sql: ok"

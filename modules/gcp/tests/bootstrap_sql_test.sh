#!/usr/bin/env bash
# Runs bootstrap.sh against a temporary local PostgreSQL that copies the Cloud SQL roles.
# Needs PostgreSQL 16 or later, setsid and a user other than root. Set PG_BIN if initdb is not on PATH.
set -euo pipefail

module="$(cd "$(dirname "$0")/.." && pwd)"
bin="${PG_BIN:-$(dirname "$(command -v initdb)")}"
export PATH="$bin:$PATH"
dir="$(mktemp -d)"
trap 'pg_ctl -D "$dir/data" -m immediate stop >/dev/null 2>&1 || true; rm -r "$dir"' EXIT
initdb -D "$dir/data" -U postgres -A trust >/dev/null
# Every login but the superuser needs its password.
printf 'local all postgres trust\nlocal all all scram-sha-256\n' >"$dir/data/pg_hba.conf"
pg_ctl -D "$dir/data" -o "-k $dir -c listen_addresses=" -l "$dir/log" -w start >/dev/null

# query USER PASSWORD SQL
query() { PGPASSWORD="$2" psql -X -h "$dir" -U "$1" -d fideslayer_registry -v ON_ERROR_STOP=1 -Atc "$3"; }
super() { query postgres "" "$1"; }
# bootstrap RUNTIME_PASSWORD. setsid: without a terminal, psql reads the new password from stdin, as in the job.
bootstrap() {
  PGHOST="$dir" PGUSER=fideslayer_api PGPASSWORD=admin PGDATABASE=fideslayer_registry \
    RUNTIME_ROLE=fideslayer_runtime RUNTIME_PASSWORD="$1" BOOTSTRAP_SQL="$(cat "$module/bootstrap/bootstrap.sql")" \
    setsid -w sh -c "$(cat "$module/bootstrap/bootstrap.sh")"
}
expect() { [ "$2" = "$3" ] || { echo "FAIL $1: got '$2', want '$3'" >&2; exit 1; }; }
create_admin="CREATE ROLE fideslayer_api LOGIN PASSWORD 'admin' CREATEDB CREATEROLE IN ROLE cloudsqlsuperuser"

psql -X -q -h "$dir" -U postgres -d postgres -v ON_ERROR_STOP=1 \
  -c "CREATE ROLE cloudsqlsuperuser NOLOGIN CREATEDB CREATEROLE" -c "$create_admin" \
  -c "CREATE DATABASE fideslayer_registry OWNER cloudsqlsuperuser"
# The job must not depend on pg_database_owner owning the public schema.
super "ALTER SCHEMA public OWNER TO cloudsqlsuperuser" >/dev/null
# An earlier deployment: the admin ran the migrations.
query fideslayer_api admin "CREATE EXTENSION citext; CREATE TABLE old_data (id serial, name citext); INSERT INTO old_data (name) VALUES ('a')" >/dev/null

bootstrap first-password
bootstrap second-password

expect "role attributes" "$(super "SELECT rolcanlogin, rolsuper, rolcreatedb, rolcreaterole FROM pg_roles WHERE rolname = 'fideslayer_runtime'")" "t|f|f|f"
expect "no cloudsqlsuperuser" "$(super "SELECT pg_has_role('fideslayer_runtime', 'cloudsqlsuperuser', 'member')")" "f"
expect "database owner" "$(super "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname = current_database()")" "fideslayer_runtime"
expect "old table owner" "$(super "SELECT tableowner FROM pg_tables WHERE tablename = 'old_data'")" "fideslayer_runtime"
query fideslayer_runtime second-password "ALTER TABLE old_data ADD COLUMN added int; INSERT INTO old_data (name) VALUES ('b'); CREATE TABLE new_data (id int)" >/dev/null
# The old registry revision still connects as the admin until the new one takes over.
expect "admin still reads" "$(query fideslayer_api admin "SELECT count(*) FROM old_data")" "2"

# A recreated admin login.
super "DROP ROLE fideslayer_api" >/dev/null
super "$create_admin" >/dev/null
bootstrap second-password
if message="$(CLOUD_RUN_EXECUTION=run-42 bootstrap third-password 2>&1)"; then
  echo "FAIL recreated admin changed the password" >&2
  exit 1
fi
[[ $message == *"Run: run-42"* ]] || { echo "FAIL failure without the run code: $message" >&2; exit 1; }
super "ALTER ROLE fideslayer_runtime PASSWORD 'third-password'" >/dev/null
bootstrap third-password

# A failed password change must not put the password in the server log.
super "DROP ROLE IF EXISTS other; CREATE ROLE other LOGIN PASSWORD 'other'" >/dev/null
printf '%s\n%s\n' leaked-password leaked-password |
  PGPASSWORD=other setsid -w psql -X -h "$dir" -U other -d fideslayer_registry -v ON_ERROR_STOP=1 \
    -v runtime_role=fideslayer_runtime -f "$module/bootstrap/bootstrap.sql" >/dev/null 2>&1 && { echo "FAIL other ran the bootstrap" >&2; exit 1; }
grep -qE "ALTER USER \"?fideslayer_runtime\"? PASSWORD 'SCRAM-SHA-256" "$dir/log" || { echo "FAIL no hashed statement in the log" >&2; exit 1; }
! grep -qE '(first|second|third|leaked)-password' "$dir/log" || { echo "FAIL clear-text password in the log" >&2; exit 1; }
echo "bootstrap: ok"

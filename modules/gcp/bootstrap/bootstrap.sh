# Command of the database bootstrap job (POSIX sh). The PG* variables name the admin login.
# Also needs RUNTIME_ROLE, RUNTIME_PASSWORD and BOOTSTRAP_SQL (the text of bootstrap.sql).
set -eu
# Every failure names the job execution, to find its logs. Cloud Run sets CLOUD_RUN_EXECUTION.
trap 'status=$?; [ "$status" -eq 0 ] || echo "Database bootstrap failed. Run: ${CLOUD_RUN_EXECUTION:-local}" >&2' EXIT

# A recreated admin login has no rights on a runtime role that an earlier admin created.
locked_out="$(psql -X -v ON_ERROR_STOP=1 -Atc "SELECT NOT pg_has_role(current_user, oid, 'MEMBER WITH ADMIN OPTION') FROM pg_roles WHERE rolname = '$RUNTIME_ROLE'")"
if [ "$locked_out" = t ]; then
  # Nothing is left to do when the runtime login works and owns the database.
  ready="$(PGUSER="$RUNTIME_ROLE" PGPASSWORD="$RUNTIME_PASSWORD" psql -X -v ON_ERROR_STOP=1 -Atc \
    "SELECT pg_get_userbyid(datdba) = current_user FROM pg_database WHERE datname = current_database()")" || ready=f
  if [ "$ready" = t ]; then
    echo "The runtime role is already set up."
    exit 0
  fi
  echo "The admin login cannot change $RUNTIME_ROLE. Set its password to the value in Secret Manager (gcloud sql users set-password), then run the job again." >&2
  exit 1
fi

printf '%s\n' "$BOOTSTRAP_SQL" >/tmp/bootstrap.sql
printf '%s\n%s\n' "$RUNTIME_PASSWORD" "$RUNTIME_PASSWORD" |
  psql -X -v ON_ERROR_STOP=1 -v runtime_role="$RUNTIME_ROLE" --single-transaction -f /tmp/bootstrap.sql

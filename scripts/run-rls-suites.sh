#!/usr/bin/env bash
# Run all Gifto RLS suites against a disposable Postgres (P0-02, H-17).
#
# Usage:
#   PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGPASSWORD=... PGDATABASE=gifto_rls_test \
#     scripts/run-rls-suites.sh [suite-file ...]
#
# With no arguments, runs every supabase/tests/*_test.sql file (17 suites at
# HEAD e4586b1 + any added later — the list is discovered, never hardcoded).
#
# Requirements:
#   - A DISPOSABLE database only. The suites are destructive and refuse to run
#     unless gifto.rls_test_disposable = 'yes' is set in the psql session.
#     Never point this script at a hosted or production database.
#   - The target must be loopback/private on port 5432 and carry the
#     gifto_rehearsal_control marker. Provision it once with:
#     GIFTO_REHEARSAL_PROVISION=yes node scripts/rehearsal-target-guard.mjs --provision-marker --confirm
#   - psql on PATH. Migrations are applied as $PGUSER; the storage stub and
#     the auth emulation (plain-Postgres only) are applied first.
#   - Each suite runs against a fresh schema: public is dropped and all
#     migrations re-applied before every suite, per the README recipe, because
#     some assertions use exact row counts.
#
# Exit code: non-zero if any suite fails; the failing suite name is printed.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

unset NODE_OPTIONS NODE_PATH BASH_ENV ENV PSQLRC PGSYSCONFDIR \
  PGSERVICE PGSERVICEFILE PGHOSTADDR PGOPTIONS PGPASSFILE \
  PGTARGETSESSIONATTRS PGREQUIRESSL PGSSLCOMPRESSION PGSSLCERT \
  PGSSLKEY PGSSLROOTCERT PGSSLPASSWORD PGSSLCRL PGSSLCRLDIR \
  PGSSLSESSIONTICKETS PGSSLMODE PGGSSENCMODE PGGSSLIB PGKRBSRVNAME \
  PGGSSDELEGATION PGCHANNELBINDING PGCLIENTENCODING PGTZ

NODE_BIN="$(command -v node || true)"
case "$NODE_BIN" in
  /*|[A-Za-z]:[\\/]*) ;;
  *)
    echo "run-rls-suites: node is required on an absolute PATH entry." >&2
    exit 2
    ;;
esac
PSQL_BIN="$(command -v psql || true)"
case "$PSQL_BIN" in
  /*|[A-Za-z]:[\\/]*) ;;
  *)
    echo "run-rls-suites: psql must resolve to an absolute path." >&2
    exit 2
    ;;
esac

"$NODE_BIN" "$ROOT/scripts/rehearsal-target-guard.mjs" --check
export PGSSLMODE="${PGSSLMODE:-prefer}"
export PGCONNECT_TIMEOUT="${PGCONNECT_TIMEOUT:-10}"

# Rollback SQL must never be executed as a forward migration. Fail before
# touching the database if one was accidentally left in migrations/.
if find "$ROOT/supabase/migrations" -maxdepth 1 -type f -iname '*rollback*' | grep -q .; then
  echo "run-rls-suites: rollback SQL found in supabase/migrations; move it to supabase/rollbacks/." >&2
  exit 2
fi

guard_suite() {
  "$NODE_BIN" "$ROOT/scripts/rehearsal-target-guard.mjs" --check-suite "$1"
}

guard_sql() {
  "$NODE_BIN" "$ROOT/scripts/rehearsal-target-guard.mjs" --check-sql "$1" > /dev/null
}

SUITES=()
if [ "$#" -gt 0 ]; then
  for suite in "$@"; do
    SUITES+=("$(guard_suite "$suite")")
  done
else
  for suite in "$ROOT"/supabase/tests/*_test.sql; do
    SUITES+=("$(guard_suite "$suite")")
  done
fi

SQL_FILES=(
  "$ROOT/scripts/auth-emulation.sql"
  "$ROOT/supabase/tests/storage_stub.sql"
  "$ROOT/supabase/tests/test_helpers.sql"
)
for migration in "$ROOT"/supabase/migrations/*.sql; do
  SQL_FILES+=("$migration")
done
SQL_FILES+=("${SUITES[@]}")
for file in "${SQL_FILES[@]}"; do
  guard_sql "$file"
done

PSQL=(
  "$PSQL_BIN"
  -X
  -w
  -v ON_ERROR_STOP=1
  -h "$PGHOST"
  -p "$PGPORT"
  -U "$PGUSER"
  -d "$PGDATABASE"
)

psql_cmd() {
  "${PSQL[@]}" "$@"
}

apply_schema() {
  local migration name
  # Auth emulation only when the server does not already provide auth.users
  # (the supabase/postgres image does; plain Postgres does not).
  if ! psql_cmd -tAc "select to_regclass('auth.users')" | grep -qx "auth.users"; then
    psql_cmd -f "$ROOT/scripts/auth-emulation.sql" > /dev/null
  fi
  psql_cmd -f "$ROOT/supabase/tests/storage_stub.sql" > /dev/null
  for migration in "$ROOT"/supabase/migrations/*.sql; do
    name="$(basename "$migration")"
    case "${name,,}" in
      *rollback*)
        echo "run-rls-suites: refusing to apply rollback SQL as a forward migration: $name" >&2
        exit 2
        ;;
    esac
    psql_cmd -f "$migration" > /dev/null
  done
  # Test-only order helpers (R-03): gifto_test.place_order* builds expected
  # prices from live rows and calls the price-check RPCs. Test infrastructure
  # only — never applied to a hosted project.
  psql_cmd -f "$ROOT/supabase/tests/test_helpers.sql" > /dev/null
}

reset_schema() {
  psql_cmd -c "drop schema if exists public cascade; create schema public; grant usage on schema public to anon, authenticated, service_role;" > /dev/null
}

failures=0
# The per-suite reset grants usage on public to the API roles, so the roles
# must exist before the first reset. On plain Postgres the auth emulation
# creates them; on the supabase/postgres image they already exist.
if ! psql_cmd -tAc "select to_regclass('auth.users')" | grep -qx "auth.users"; then
  psql_cmd -f "$ROOT/scripts/auth-emulation.sql" > /dev/null
fi
for suite in "${SUITES[@]}"; do
  suite_name="$(basename "$suite")"
  echo "=== RLS suite: $suite_name ==="
  reset_schema
  apply_schema
  if psql_cmd -c "set gifto.rls_test_disposable = 'yes';" -f "$suite" > "/tmp/gifto-rls-$suite_name.log" 2>&1; then
    echo "PASS: $suite_name"
  else
    echo "FAIL: $suite_name (see /tmp/gifto-rls-$suite_name.log)" >&2
    tail -20 "/tmp/gifto-rls-$suite_name.log" >&2
    failures=$((failures + 1))
  fi
done

echo "RLS suites run: ${#SUITES[@]}, failed: $failures"
[ "$failures" -eq 0 ]

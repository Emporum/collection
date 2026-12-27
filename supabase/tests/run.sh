#!/usr/bin/env bash
# Builds a scratch database from stub + migrations and runs every SQL test file.
# Usage: PGHOST=/tmp PGPORT=5433 PGUSER=postgres supabase/tests/run.sh [file.sql ...]
# Never point this at real data: it DROPS and recreates the database named by $TEST_DB (default collection_test).
set -euo pipefail
cd "$(dirname "$0")/../.."
DB="${TEST_DB:-collection_test}"
export PGOPTIONS="${PGOPTIONS:--c client_min_messages=warning}"
psql -v ON_ERROR_STOP=1 -q -d postgres -c "drop database if exists $DB" -c "create database $DB"
P="psql -v ON_ERROR_STOP=1 -q -d $DB"
$P -f supabase/tests/stub_supabase.sql
for m in supabase/migrations/*.sql; do echo "== apply $m"; $P -f "$m"; done
files=("$@"); [ ${#files[@]} -eq 0 ] && files=(supabase/tests/sql/*.sql)
fail=0
for f in "${files[@]}"; do
  echo "== $f"
  PGOPTIONS="-c client_min_messages=notice -c statement_timeout=60000" $P -f "$f" >/tmp/sqltest.out 2>&1 || true
  (grep -E "ERROR|FAIL" /tmp/sqltest.out || true) | head -5
  if grep -qE "ERROR|FAIL" /tmp/sqltest.out; then fail=1; echo "!! $f FAILED"; else echo "ok $f ($(grep -c 'PASS:' /tmp/sqltest.out) assertions passed)"; fi
done
[ $fail -eq 0 ] && echo "ALL SQL TESTS PASSED" || { echo "SQL TESTS FAILED"; exit 1; }

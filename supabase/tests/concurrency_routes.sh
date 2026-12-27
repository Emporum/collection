#!/usr/bin/env bash
# Route-assignment and rate-limit races (0010/0011). Run after supabase/tests/run.sh (uses its fixtures).
set -uo pipefail
DB="${TEST_DB:-collection_test}"; T=$(mktemp -d); pass=0; fails=0
OWN=a1000000-0000-0000-0000-000000000001; A=a9000000-0000-0000-0000-000000000001
as() { psql -X -q -At -v VERBOSITY=terse -d "$DB" -c "set role authenticated" -c "select set_config('request.jwt.claims','{\"sub\":\"$OWN\"}',false)" -c "$1" 2>&1 | tail -n 1; }
check() { if [ "$2" = "$3" ]; then echo "PASS: $1 (got $2)"; pass=$((pass+1)); else echo "FAIL: $1 (expected $3, got $2)"; fails=$((fails+1)); fi; }
B=$(as "select create_route('Race B $RANDOM', 2::smallint)")
ids=(); for i in $(seq 1 20); do ids+=("$(as "select bill_id from create_bill('RR$RANDOM-', $i, 0, 10, null, null, null, '$A')")"); done
ARR=$(IFS=,; echo "${ids[*]}")
: > $T/all
for round in $(seq 1 15); do
  ( as "select assign_bills_to_route('{$ARR}'::uuid[], '$B')" >> $T/all ) &
  ( as "select set_bill_route('${ids[19]}', '$A')" >> $T/all ) &
  ( as "select set_bill_route('${ids[0]}', '$B')" >> $T/all ) &
  ( as "select update_route('$B', 'Race B$round $RANDOM', 3::smallint, true)" >> $T/all ) &
  wait
done
check "bulk vs single vs route edit: deadlocks or errors" "$(grep -ci 'deadlock\|ERROR' $T/all)" 0
: > $T/rl
for i in $(seq 1 20); do ( psql -X -q -At -d "$DB" -c "set role service_role" -c "select consume_rate_limit('race:$$-key', 5, 60)" >> $T/rl ) & done; wait
check "20 parallel rate-limit calls: exactly the maximum allowed" "$(grep -c '^t$' $T/rl)" 5
echo "concurrency_routes: $pass passed, $fails failed"; rm -rf "$T"; [ $fails -eq 0 ]

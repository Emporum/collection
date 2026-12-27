#!/usr/bin/env bash
# Duplicate and lost-response races for record_handover_once. Run after supabase/tests/run.sh.
set -uo pipefail
DB="${TEST_DB:-collection_test}"; T=$(mktemp -d); pass=0; fails=0
OWN=a1000000-0000-0000-0000-000000000001; SP=a3000000-0000-0000-0000-000000000001
as() { psql -X -q -At -v VERBOSITY=terse -d "$DB" -c "set role authenticated" -c "select set_config('request.jwt.claims','{\"sub\":\"$OWN\"}',false)" -c "$1" 2>&1 | tail -n 1; }
call() { echo "select record_handover_once('$1','period',null,'$SP',current_date,current_date,current_date,$2,0,'race')->>'result'"; }
count() { psql -X -At -d "$DB" -c "select count(*) from cash_handovers where idempotency_key='$1'"; }
check() { if [ "$2" = "$3" ]; then echo "PASS: $1 (got $2)"; pass=$((pass+1)); else echo "FAIL: $1 (expected $3, got $2)"; fails=$((fails+1)); fi; }
bad=0
for round in $(seq 1 15); do
  K=$(cat /proc/sys/kernel/random/uuid); : > $T/r
  for i in $(seq 1 8); do as "$(call $K 5)" >> $T/r & done; wait
  [ "$(grep -c '^created$' $T/r)" = 1 ] && [ "$(grep -c '^duplicate$' $T/r)" = 7 ] && [ "$(count $K)" = 1 ] || bad=$((bad+1))
done
check "15 rounds of 8 simultaneous duplicates: rounds not exactly 1 row" $bad 0
K=$(cat /proc/sys/kernel/random/uuid); : > $T/r
as "$(call $K 5)" >> $T/r & as "$(call $K 6)" >> $T/r & wait
check "simultaneous different payloads: one conflict" "$(grep -c HANDOVER_KEY_CONFLICT $T/r)" 1
check "simultaneous different payloads: one row" "$(count $K)" 1
# Lost response: the client gives up while the database is still committing, then retries.
K=$(cat /proc/sys/kernel/random/uuid)
timeout 0.6 psql -X -q -d "$DB" -c "set role authenticated" -c "select set_config('request.jwt.claims','{\"sub\":\"$OWN\"}',false)" \
  -c "begin; $(call $K 5); commit; select pg_sleep(3)" >/dev/null 2>&1
sleep 0.3
check "response lost after commit: retry" "$(as "$(call $K 5)")" duplicate
check "response lost after commit: rows" "$(count $K)" 1
echo "concurrency_handover: $pass passed, $fails failed"; rm -rf "$T"; [ $fails -eq 0 ]

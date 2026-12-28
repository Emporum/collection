#!/usr/bin/env bash
# P0 regression races (F-01): lock-order inversion between salesperson-row locks and bill/payment/handover work.
# Requires the fixtures from supabase/tests/run.sh in $TEST_DB. ITER (default 100) controls the verify-vs-deactivate repetitions.
set -uo pipefail
DB="${TEST_DB:-collection_test}"; T=$(mktemp -d); pass=0; fails=0
ITER="${ITER:-100}"; ITER2="${ITER2:-50}"
OWN=a1000000-0000-0000-0000-000000000001; U3=a2000000-0000-0000-0000-000000000003; S3=a3000000-0000-0000-0000-000000000003; BIZ=a0000000-0000-0000-0000-000000000001
as() { psql -X -q -At -v VERBOSITY=terse -d "$DB" -c "set role authenticated" -c "select set_config('request.jwt.claims','{\"sub\":\"$1\"}',false)" -c "$2" 2>&1 | tail -n 1; }
asx() { psql -X -q -At -v VERBOSITY=terse -d "$DB" -c "set lock_timeout='${3:-0}'" -c "set role authenticated" -c "select set_config('request.jwt.claims','{\"sub\":\"$1\"}',false)" -c "$2" 2>&1 | tail -n 1; }
sq() { psql -X -q -At -v VERBOSITY=terse -d "$DB" -c "$1" 2>&1 | tail -n 1; }
check() { if [ "$2" = "$3" ]; then echo "PASS: $1 (got $2)"; pass=$((pass+1)); else echo "FAIL: $1 (expected $3, got $2)"; fails=$((fails+1)); fi; }
nb() { as $OWN "select bill_id from create_bill('$1', $((RANDOM*1000+RANDOM)), 0, $2, null, null, null, 'a9000000-0000-0000-0000-000000000001')"; }
sq "select 1" | grep -q "^1$" || { echo "FAIL: preflight: database $DB not reachable (refusing to report vacuous results)"; exit 2; }
reset_s3() { sq "update salespersons set active=true, deactivated_at=null where id='$S3'; update profiles set active=true where salesperson_id='$S3'" >/dev/null; }

# ---- D1. deterministic reproduction of the exact cycle (timing forced with pg_sleep) ----
reset_s3; B=$(nb 'P0D-' 500); as $OWN "select assign_bills('$S3', array['$B']::uuid[], null)" >/dev/null   # deactivation must reach this bill's lock
( psql -X -q -At -v VERBOSITY=terse -d "$DB" <<SQL > $T/a 2>&1
begin; select 1 from bills where id='$B' for update; select pg_sleep(1.5);
select 1 from salespersons where id='$S3' for key share; commit;
SQL
) & 
sleep 0.5; as $OWN "select deactivate_salesperson('$S3','forced cycle')" > $T/b; wait
check "D1 forced cycle (bill lock -> salesperson key-share vs deactivate): no deadlock on either side" "$(cat $T/a $T/b | grep -ci 'deadlock')" 0
check "D1 deactivation still took effect" "$(sq "select active::text from salespersons where id='$S3'")" false

# ---- D2. lock compatibility: FK-insert key-share on the parent row must never block owner row operations ----
holdks() { # table where seconds  -> holds FOR KEY SHARE in background
  ( psql -X -q -At -d "$DB" -c "begin" -c "select 1 from $1 where $2 for key share" -c "select pg_sleep($3)" -c "commit" >/dev/null 2>&1 ) & sleep 0.4; }
reset_s3; SP2=$(as $OWN "select create_salesperson('LockProbe $RANDOM')")
holdks salespersons "id='$SP2'" 3
asx $OWN "select deactivate_salesperson('$SP2','probe')" 1500ms >/dev/null
check "D2a deactivate_salesperson completed (not blocked by a key-share holder)" "$(sq "select active::text from salespersons where id='$SP2'")" false
holdks salespersons "id='$SP2'" 3
asx $OWN "select reactivate_salesperson('$SP2')" 1500ms >/dev/null
check "D2b reactivate_salesperson completed (not blocked)" "$(sq "select active::text from salespersons where id='$SP2'")" true
holdks salespersons "id='$SP2'" 3
RN="Renamed$RANDOM"; asx $OWN "select rename_salesperson('$SP2','$RN')" 1500ms >/dev/null
check "D2c rename_salesperson completed (not blocked)" "$(sq "select name from salespersons where id='$SP2'")" "$RN"
holdks salespersons "id='$SP2'" 3
asx $OWN "select create_invitation('$SP2','probe$RANDOM@x.test','$(printf probe$RANDOM | sha256sum | cut -d' ' -f1)')" 1500ms >/dev/null
check "D2e create_invitation completed (not blocked)" "$(sq "select count(*) from salesperson_invitations where salesperson_id='$SP2' and status='pending'")" 1
wait
# payment row held key-share (what a reconciliation insert does) must not block reverse_payment
B=$(nb 'P0K-' 500); as $OWN "select record_collection('[{\"bill_id\":\"$B\",\"amount\":\"100\"}]'::jsonb, null, 'cash', 'o', null, null, null, 'p0k-key-$RANDOM$RANDOM')" >/dev/null
P=$(sq "select id from payments where bill_id='$B' and kind='payment'")
holdks payments "id='$P'" 3
asx $OWN "select reverse_payment('$P','probe reversal')" 1500ms >/dev/null
check "D2f reverse_payment completed (not blocked by a key-share holder on the payment row)" "$(sq "select count(*) from payments where reverses_payment_id='$P'")" 1
wait

# ---- R. repeated races ----
race() { # label iterations setup_fn  (setup echoes "A_SQL|B_SQL")
  local label=$1 n=$2 dl=0 bad=0 i; for i in $(seq 1 $n); do
    IFS='|' read -r A B V <<< "$($3 $i)"
    ( as $OWN "$A" > $T/ra ) & ( as $OWN "$B" > $T/rb ) & wait
    grep -qi 'deadlock' $T/ra $T/rb && dl=$((dl+1))
    [ "$(sq "$V")" = true ] || bad=$((bad+1))          # both operations must have completed with the expected end state
  done; check "$label: deadlock aborts over $n rounds" "$dl" 0; check "$label: rounds where both operations did not complete correctly" "$bad" 0; }
setup_verify_deact() { reset_s3; local b=$(nb 'P0V-' 500); as $OWN "select assign_bills('$S3', array['$b']::uuid[], null)" >/dev/null
  as $U3 "select submit_collection('$b', 50, 'cash', null, null, null, 'p0v-$RANDOM$RANDOM$1')" >/dev/null
  local s=$(sq "select id from collection_submissions where bill_id='$b'"); echo "select verify_submission('$s')|select deactivate_salesperson('$S3','race')|select ((select status from collection_submissions where id='$s')='verified' and not (select active from salespersons where id='$S3'))::text"; }
race "R1 verify_submission vs deactivate_salesperson" $ITER setup_verify_deact
reset_s3
setup_record_deact() { reset_s3; local b=$(nb 'P0R-' 500); local a=$(as $OWN "select assign_bills('$S3', array['$b']::uuid[], null)")
  echo "select record_collection('[{\"bill_id\":\"$b\",\"amount\":\"100\"}]'::jsonb, null, 'cash', 'o', '$a', null, null, 'p0r-$RANDOM$RANDOM$1')|select deactivate_salesperson('$S3','race')|select (exists (select 1 from payments where bill_id='$b' and kind='payment') and not (select active from salespersons where id='$S3'))::text"; }
race "R2 record_collection(assignment) vs deactivate_salesperson" $ITER2 setup_record_deact
setup_reverse_deact() { reset_s3; local b=$(nb 'P0X-' 500); local a=$(as $OWN "select assign_bills('$S3', array['$b']::uuid[], null)")
  as $OWN "select record_collection('[{\"bill_id\":\"$b\",\"amount\":\"100\"}]'::jsonb, null, 'cash', 'o', '$a', null, null, 'p0x-$RANDOM$RANDOM$1')" >/dev/null
  local p=$(sq "select id from payments where bill_id='$b' and kind='payment'"); echo "select reverse_payment('$p','race reversal')|select deactivate_salesperson('$S3','race')|select (exists (select 1 from payments where reverses_payment_id='$p') and not (select active from salespersons where id='$S3'))::text"; }
race "R3 reverse_payment vs deactivate_salesperson" $ITER2 setup_reverse_deact
setup_verify_react() { reset_s3; local b=$(nb 'P0Y-' 500); as $OWN "select assign_bills('$S3', array['$b']::uuid[], null)" >/dev/null
  as $U3 "select submit_collection('$b', 50, 'cash', null, null, null, 'p0y-$RANDOM$RANDOM$1')" >/dev/null
  local s=$(sq "select id from collection_submissions where bill_id='$b'")
  sq "update salespersons set active=false where id='$S3'; update profiles set active=false where salesperson_id='$S3'" >/dev/null
  echo "select verify_submission('$s')|select reactivate_salesperson('$S3')|select ((select status from collection_submissions where id='$s')='verified' and (select active from salespersons where id='$S3'))::text"; }
race "R4 verify_submission vs reactivate_salesperson" $ITER2 setup_verify_react

# ---- R5. reverse_payment vs confirm_handover on the same handover: no lost reconciliation item, no deadlock, consistent outcome ----
setup_rev_conf() { reset_s3; local b=$(nb 'P0H-' 1000); local a=$(as $OWN "select assign_bills('$S3', array['$b']::uuid[], null)")
  as $U3 "select submit_collection('$b', 300, 'cash', null, null, null, 'p0h-$RANDOM$RANDOM$1')" >/dev/null
  local s=$(sq "select id from collection_submissions where bill_id='$b'"); as $OWN "select verify_submission('$s')" >/dev/null
  local p=$(sq "select id from payments where submission_id='$s'"); local h=$(as $OWN "select record_handover_once(gen_random_uuid(),'assignment','$a',null,null,null,null,300,0,null)->>'id'")
  echo "select reverse_payment('$p','race reversal')|select confirm_handover('$h', true, null, null, 'racing confirm')|$h|$p"; }
dl=0; lost=0; incons=0
for i in $(seq 1 $ITER2); do
  IFS='|' read -r A B H P <<< "$(setup_rev_conf $i)"
  ( as $OWN "$A" > $T/ra ) & ( as $OWN "$B" > $T/rb ) & wait
  grep -qi 'deadlock' $T/ra $T/rb && dl=$((dl+1))
  [ "$(sq "select count(*) from reconciliation_items where handover_id='$H'")" = 1 ] || lost=$((lost+1))
  # consistent: reversal known at confirmation <=> cash_reversed=300 & disputed; else confirmed with 0 discrepancy
  [ "$(sq "select ((cash_reversed=300 and status='disputed' and cash_discrepancy=-300) or (cash_reversed=0 and status='confirmed' and cash_discrepancy=0))::text from cash_handovers where id='$H'")" = true ] || incons=$((incons+1))
done
check "R5 reverse_payment vs confirm_handover: deadlock aborts over $ITER2 rounds" "$dl" 0
check "R5 reverse_payment vs confirm_handover: rounds with a missing/duplicate reconciliation item" "$lost" 0
check "R5 reverse_payment vs confirm_handover: rounds with an inconsistent handover outcome" "$incons" 0
reset_s3
echo "concurrency_p0: $pass passed, $fails failed"; [ $fails -eq 0 ]

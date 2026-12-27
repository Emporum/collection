#!/usr/bin/env bash
# Parallel-session race tests against real PostgreSQL. Run AFTER supabase/tests/run.sh (uses the fixtures it leaves in $TEST_DB).
# Usage: PGHOST=/tmp PGPORT=5433 PGUSER=postgres supabase/tests/concurrency.sh
set -uo pipefail
DB="${TEST_DB:-collection_test}"; T=$(mktemp -d); pass=0; fails=0
OWN=a1000000-0000-0000-0000-000000000001; U1=a2000000-0000-0000-0000-000000000001; U2=a2000000-0000-0000-0000-000000000002
SP1=a3000000-0000-0000-0000-000000000001; SP2=a3000000-0000-0000-0000-000000000002
as() { local uid="$1"; psql -X -q -At -v VERBOSITY=terse -d "$DB" -c "set role authenticated" -c "select set_config('request.jwt.claims','{\"sub\":\"$uid\"}',false)" -c "$2" 2>&1 | tail -n 1; }
su_() { psql -X -q -At -v VERBOSITY=terse -d "$DB" -c "$1" 2>&1 | tail -n 1; }
check() { if [ "$2" = "$3" ]; then echo "PASS: $1 (got $2)"; pass=$((pass+1)); else echo "FAIL: $1 (expected $3, got $2)"; fails=$((fails+1)); fi; }
par() { # n uid sql -> outputs in $T/o.N
  local n=$1 uid=$2 sql=$3 i; rm -f $T/o.*; for i in $(seq 1 $n); do ( as "$uid" "${sql//@I@/$i}" > $T/o.$i ) & done; wait; }
cnt() { cat $T/o.* | grep -c "$1" || true; }
newbill() { as $OWN "select bill_id from create_bill('$1', $2, 0, $3, null, null, null, 'a9000000-0000-0000-0000-000000000001')"; }

# 1. same bill number created concurrently -> exactly one wins
par 10 $OWN "select bill_id from create_bill('RACE-', 1, 0, 100, null, null, null, 'a9000000-0000-0000-0000-000000000001')"
check "concurrent create_bill same number: successes" "$(cnt '^[0-9a-f]\{8\}-')" 1
check "concurrent create_bill same number: DUPLICATE_BILL rejections" "$(cnt 'DUPLICATE_BILL')" 9

# 2. concurrent submissions on one bill must not over-reserve (balance 1000, 300 each -> max 3)
B=$(newbill 'CC-' 1 1000); as $OWN "select assign_bills('$SP1', array['$B']::uuid[], null)" >/dev/null
par 10 $U1 "select submit_collection('$B', 300, 'cash', null, null, null, 'race-key-@I@-aaaa')"
check "concurrent submissions: created" "$(cnt '"result": "created"\|"result":"created"')" 3
check "concurrent submissions: rejected as OVERPAYMENT" "$(cnt 'OVERPAYMENT')" 7
check "reserved total never exceeds balance" "$(su_ "select (sum(amount) <= 1000)::text from collection_submissions where bill_id='$B' and status='pending'")" true

# 3. same idempotency key fired concurrently -> one created, rest duplicate, one row
B2=$(newbill 'CC-' 2 1000); as $OWN "select assign_bills('$SP1', array['$B2']::uuid[], null)" >/dev/null
par 8 $U1 "select submit_collection('$B2', 100, 'upi', null, null, null, 'same-key-0001')"
check "same key concurrently: created" "$(cnt '"result": "created"\|"result":"created"')" 1
check "same key concurrently: duplicate" "$(cnt '"result": "duplicate"\|"result":"duplicate"')" 7
check "same key concurrently: rows" "$(su_ "select count(*) from collection_submissions where bill_id='$B2'")" 1

# 4. double / concurrent verification -> exactly one ledger row
SUB=$(su_ "select id from collection_submissions where bill_id='$B2'")
par 8 $OWN "select verify_submission('$SUB')"
check "concurrent verify: verified" "$(cnt '"result": "verified"\|"result":"verified"')" 1
check "concurrent verify: ALREADY_VERIFIED" "$(cnt 'ALREADY_VERIFIED')" 7
check "concurrent verify: ledger rows" "$(su_ "select count(*) from payments where submission_id='$SUB'")" 1

# 5. concurrent owner collections with one idempotency key
B3=$(newbill 'CC-' 3 500)
par 6 $OWN "select record_collection('[{\"bill_id\":\"$B3\",\"amount\":\"100\"}]'::jsonb, null, 'cash', 'o', null, null, null, 'owner-race-0001')"
check "owner concurrent same key: recorded" "$(cnt '"result": "recorded"\|"result":"recorded"')" 1
check "owner concurrent same key: payments" "$(su_ "select count(*) from payments where bill_id='$B3'")" 1

# 6. owner payment vs pending verification: never over-collect the ledger
B4=$(newbill 'CC-' 4 500); as $OWN "select assign_bills('$SP2', array['$B4']::uuid[], null)" >/dev/null
as $U2 "select submit_collection('$B4', 400, 'cash', null, null, null, 'ovr-key-0001')" >/dev/null
S4=$(su_ "select id from collection_submissions where bill_id='$B4'")
( as $OWN "select record_collection('[{\"bill_id\":\"$B4\",\"amount\":\"400\"}]'::jsonb, null, 'cash', 'o', null, null, null, 'owner-vs-pend-0001')" > $T/a ) &
( as $OWN "select verify_submission('$S4')" > $T/b ) & wait
check "owner entry vs verify: ledger never exceeds bill amount" "$(su_ "select (coalesce(sum(amount),0) <= 500)::text from payments where bill_id='$B4'")" true
check "owner entry vs verify: exactly one of the two wins" "$( (grep -c 'recorded' $T/a; grep -c 'verified' $T/b) | paste -sd+ | bc)" 1

# 7. reassignment racing a collection: either the submission lands before the move or it is refused; never a submission for a non-holder after
B5=$(newbill 'CC-' 5 1000); as $OWN "select assign_bills('$SP1', array['$B5']::uuid[], null)" >/dev/null
( as $OWN "select reassign_bill('$B5', '$SP2', 'race move')" > $T/a ) &
( as $U1 "select submit_collection('$B5', 100, 'cash', null, null, null, 'reasg-key-0001')" > $T/b ) & wait
check "reassign race: reassignment succeeded" "$(grep -c '^[0-9a-f]\{8\}-' $T/a)" 1
check "reassign race: old salesperson result is created-or-NOT_ASSIGNED (no other error)" "$(grep -c 'created\|NOT_ASSIGNED' $T/b)" 1
check "reassign race: bill now held by new salesperson only" "$(su_ "select count(*) from collection_assignment_items i join collection_assignments a on a.id=i.assignment_id where i.bill_id='$B5' and i.released_at is null and a.salesperson_id='$SP2'")" 1
as $U1 "select submit_collection('$B5', 1, 'cash', null, null, null, 'reasg-key-0002')" > $T/c
check "after reassignment the old salesperson is refused" "$(grep -c 'NOT_ASSIGNED' $T/c)" 1

# 8. two return decisions at once
B6=$(newbill 'CC-' 6 300); as $OWN "select assign_bills('$SP2', array['$B6']::uuid[], null)" >/dev/null
RQ=$(as $U2 "select request_return('$B6', 'race return test')")
( as $OWN "select decide_return('$RQ', true, null)" > $T/a ) & ( as $OWN "select decide_return('$RQ', false, 'keep it going')" > $T/b ) & wait
check "concurrent return decisions: exactly one NOT_PENDING" "$(cat $T/a $T/b | grep -c 'NOT_PENDING')" 1
check "concurrent return decisions: request decided once" "$(su_ "select (status in ('approved','rejected'))::text from return_requests where id='$RQ'")" true

# 9. concurrent invitation acceptance (claim -> create user -> accept). Exactly one claim, exactly one acceptance, one profile.
su_ "insert into salespersons(id,business_id,name) values ('a3000000-0000-0000-0000-0000000000f1','a0000000-0000-0000-0000-000000000001','Race Sales') on conflict do nothing" >/dev/null
H=$(printf 'race-token' | sha256sum | cut -d' ' -f1)
as $OWN "select create_invitation('a3000000-0000-0000-0000-0000000000f1', 'race@a.test', '$H')" >/dev/null
INV=$(su_ "select id from salesperson_invitations where token_hash='$H'")
su_ "insert into auth.users(id,email,raw_app_meta_data) values ('c0000000-0000-0000-0000-0000000000f1','race@a.test', jsonb_build_object('collection_invitation','$INV')) on conflict do nothing" >/dev/null
sv() { psql -X -q -At -v VERBOSITY=terse -d "$DB" -c "set role service_role" -c "$1" 2>&1 | tail -n 1; }
rm -f $T/o.*; for i in 1 2 3 4 5 6; do ( sv "select claim_invitation('$H')" > $T/o.$i ) & done; wait
check "concurrent claims: exactly one holds the claim" "$(cnt '"ok": true\|"ok":true')" 1
check "concurrent claims: the others are IN_PROGRESS" "$(cnt 'IN_PROGRESS')" 5
NONCE=$(cat $T/o.* | grep -o '"nonce": "[^"]*"' | cut -d'"' -f4)
rm -f $T/o.*; for i in 1 2 3 4 5 6; do ( sv "select accept_invitation('$H', 'c0000000-0000-0000-0000-0000000000f1', '$NONCE')" > $T/o.$i ) & done; wait
check "concurrent acceptance (same claim): ok" "$(cnt '"ok": true\|"ok":true')" 1
check "concurrent acceptance: ALREADY_ACCEPTED" "$(cnt 'INVITATION_ALREADY_ACCEPTED')" 5
check "concurrent acceptance: one profile" "$(su_ "select count(*) from profiles where salesperson_id='a3000000-0000-0000-0000-0000000000f1'")" 1
check "concurrent acceptance: stale/unknown nonce is refused" "$(sv "select accept_invitation('$H', 'c0000000-0000-0000-0000-0000000000f1', gen_random_uuid())" | grep -c 'ALREADY_ACCEPTED')" 1

# 10. deactivation racing collections: no deadlock, no unexpected errors, all bills released
su_ "insert into salespersons(id,business_id,name) values ('a3000000-0000-0000-0000-0000000000f2','a0000000-0000-0000-0000-000000000001','Race Two')" >/dev/null
su_ "insert into auth.users(id,email) values ('c0000000-0000-0000-0000-0000000000f2','race2@a.test')" >/dev/null
su_ "insert into profiles(user_id,business_id,role,salesperson_id) values ('c0000000-0000-0000-0000-0000000000f2','a0000000-0000-0000-0000-000000000001','salesperson','a3000000-0000-0000-0000-0000000000f2')" >/dev/null
for n in 7 8 9; do b=$(newbill 'CC-' $n 1000); as $OWN "select assign_bills('a3000000-0000-0000-0000-0000000000f2', array['$b']::uuid[], null)" >/dev/null; eval "BB$n=$b"; done
rm -f $T/o.*
( as $OWN "select deactivate_salesperson('a3000000-0000-0000-0000-0000000000f2', 'race deactivation')" > $T/d ) &
for i in 1 2 3 4 5 6; do ( as c0000000-0000-0000-0000-0000000000f2 "select submit_collection('$BB7', 10, 'cash', null, null, null, 'deact-key-$i-0001')" > $T/o.$i ) & done; wait
check "deactivation race: deactivation succeeded" "$(grep -c 'released_bills' $T/d)" 1
check "deactivation race: submissions are created-or-refused only (no deadlock/other errors)" "$(cat $T/o.* | grep -vc 'created\|NOT_AUTHORIZED\|NOT_ASSIGNED')" 0
check "deactivation race: no open assignment left for the salesperson" "$(su_ "select count(*) from collection_assignment_items i join collection_assignments a on a.id=i.assignment_id where a.salesperson_id='a3000000-0000-0000-0000-0000000000f2' and i.released_at is null")" 0
as c0000000-0000-0000-0000-0000000000f2 "select submit_collection('$BB7', 10, 'cash', null, null, null, 'deact-key-9-0001')" > $T/x
check "deactivated salesperson is refused afterwards" "$(grep -c 'NOT_AUTHORIZED' $T/x)" 1

# 11. concurrent bill creation in one series: all distinct, no duplicates ever
par 10 $OWN "select bill_id from create_bill('SEQ-', @I@, 0, 10, null, null, null, 'a9000000-0000-0000-0000-000000000001')"
check "concurrent distinct numbers: all created" "$(cnt '^[0-9a-f]\{8\}-')" 10
check "no duplicate bill numbers exist" "$(su_ "select count(*) from (select business_id, bill_number from bills group by 1,2 having count(*)>1) d")" 0

echo "concurrency (base): $pass passed, $fails failed"
bash "$(dirname "$0")/concurrency_p0.sh"; p0=$?
[ $fails -eq 0 ] && [ $p0 -eq 0 ]

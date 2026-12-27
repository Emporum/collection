#!/usr/bin/env bash
# Audit regression races (A-02): the invitation functions must take locks in the global order
#   salesperson -> invitation -> bill   (never invitation -> salesperson).
# Requires the fixtures from supabase/tests/run.sh in $TEST_DB.
#
# How the cycle is forced without relying on luck: PostgreSQL queues conflicting row-lock requests FIFO.
#   1. a blocker session holds the salesperson row lock;
#   2. the owner operation (deactivate / resend) queues for that row FIRST;
#   3. accept_invitation starts SECOND. If it locks the invitation before the salesperson (the old order) it now
#      holds the invitation and waits behind the owner operation, which -- once the blocker commits -- gets the
#      salesperson row and then needs the invitation: a deadlock. With the correct order accept waits without
#      holding the invitation, so the owner operation finishes and accept observes the revoked invitation.
set -uo pipefail
DB="${TEST_DB:-collection_test}"; T=$(mktemp -d); pass=0; fails=0
OWN=a1000000-0000-0000-0000-000000000001
as() { psql -X -q -At -v VERBOSITY=terse -d "$DB" -c "set role authenticated" -c "select set_config('request.jwt.claims','{\"sub\":\"$1\"}',false)" -c "$2" 2>&1 | tail -n 1; }
sv() { psql -X -q -At -v VERBOSITY=terse -d "$DB" -c "set role service_role" -c "$1" 2>&1 | tail -n 1; }
sq() { psql -X -q -At -v VERBOSITY=terse -d "$DB" -c "$1" 2>&1 | tail -n 1; }
check() { if [ "$2" = "$3" ]; then echo "PASS: $1 (got $2)"; pass=$((pass+1)); else echo "FAIL: $1 (expected $3, got $2)"; fails=$((fails+1)); fi; }
sq "select 1" | grep -q "^1$" || { echo "FAIL: preflight: database $DB not reachable (refusing to report vacuous results)"; exit 2; }

# fixture: fresh salesperson + pending invitation + claimed nonce + marked auth user.  Sets SP INV H UID NONCE.
fixture() {
  local n="$RANDOM$RANDOM"
  SP=$(as $OWN "select create_salesperson('Inv Race $n')")
  H=$(printf "audit-token-$n" | sha256sum | cut -d' ' -f1)
  as $OWN "select create_invitation('$SP', 'ar$n@a.test', '$H')" >/dev/null
  INV=$(sq "select id from salesperson_invitations where token_hash='$H'")
  UID_=$(sq "select gen_random_uuid()")
  sq "insert into auth.users(id,email,raw_app_meta_data) values ('$UID_','ar$n@a.test', jsonb_build_object('collection_invitation','$INV'))" >/dev/null
  NONCE=$(psql -X -q -At -d "$DB" -c "set role service_role" -c "select claim_invitation('$H')->>'nonce'" 2>&1 | tail -n 1)
}
hold_sp() { # holds the salesperson row lock for $2 seconds (background)
  ( psql -X -q -At -d "$DB" -c "begin" -c "select 1 from salespersons where id='$1' for no key update" -c "select pg_sleep($2)" -c "commit" >/dev/null 2>&1 ) &
}

round() { # label owner_sql_template   ->  runs: blocker, owner op (queues first), accept (queues second)
  local label="$1" owner_sql="$2" dl=0 bad=0 i N=${ROUNDS:-6}
  for i in $(seq 1 $N); do
    fixture
    hold_sp "$SP" 1.6; sleep 0.3
    ( as $OWN "${owner_sql//@SP@/$SP}" > $T/own ) & sleep 0.4
    ( sv "select accept_invitation('$H', '$UID_', '$NONCE')" > $T/acc ) &
    wait
    grep -qi 'deadlock' $T/own $T/acc && dl=$((dl+1))
    # a correct outcome: the owner operation succeeded and accept saw a revoked invitation (or, equally valid, a deactivated salesperson)
    local ok=1
    grep -qE 'INVITATION_REVOKED|SALESPERSON_INACTIVE' $T/acc || ok=0
    [ "$(sq "select count(*) from profiles where salesperson_id='$SP'")" = "0" ] || ok=0     # nothing was linked
    [ $ok -eq 1 ] || bad=$((bad+1))
  done
  check "$label: deadlock aborts over $N rounds" "$dl" 0
  check "$label: rounds with an unexpected outcome" "$bad" 0
}

round "I1 accept_invitation vs deactivate_salesperson (real functions, forced queue order)" "select deactivate_salesperson('@SP@', 'race')"
round "I2 accept_invitation vs create_invitation resend (real functions, forced queue order)" "select create_invitation('@SP@', (select email from salespersons where id='@SP@'), encode(sha256(convert_to(gen_random_uuid()::text,'UTF8')),'hex'))"

# I3. the happy path is unaffected: an uncontended claim -> accept still links exactly one profile
fixture
OUT=$(sv "select accept_invitation('$H', '$UID_', '$NONCE')")
check "I3 uncontended accept_invitation succeeds" "$(echo "$OUT" | grep -c '"ok": true\|"ok":true')" 1
check "I3 exactly one profile linked" "$(sq "select count(*) from profiles where salesperson_id='$SP'")" 1

echo "concurrency_audit: $pass passed, $fails failed"; rm -rf "$T"; [ $fails -eq 0 ]

#!/usr/bin/env bash
# Builds a DB with ONLY 0001+0002, loads legacy-style data through the legacy functions, then applies 0003 and checks the transformation.
# Usage: PGHOST=/tmp PGPORT=5433 PGUSER=postgres supabase/tests/migrate_legacy.sh   (drops/recreates $LEGACY_DB, default collection_legacy)
# This intentionally exercises the pre-0009 0001+0002 -> 0003/0004 migration stage; its seven-argument create_bill calls
# belong to that historical schema and must not be changed to the post-0009 required-route signature.
set -euo pipefail
cd "$(dirname "$0")/../.."; DB="${LEGACY_DB:-collection_legacy}"
psql -q -d postgres -c "drop database if exists $DB" -c "create database $DB"
P="psql -v ON_ERROR_STOP=1 -q -d $DB"
$P -f supabase/tests/stub_supabase.sql; $P -f supabase/migrations/0001_init.sql; $P -f supabase/migrations/0002_security_hardening.sql
$P <<'SQL'
insert into auth.users(id,email) values ('a1000000-0000-0000-0000-000000000001','o@x.test');
insert into business_profiles(id,name) values ('a0000000-0000-0000-0000-000000000001','Legacy Biz');
insert into profiles(user_id,business_id,role) values ('a1000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-000000000001','owner');
insert into salespersons(id,business_id,name) values ('a3000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-000000000001','Old Sam');
set role authenticated; select set_config('request.jwt.claims','{"sub":"a1000000-0000-0000-0000-000000000001"}',false);
do $$ declare b1 uuid; b2 uuid; b3 uuid; a uuid; p uuid; begin
  select bill_id into b1 from create_bill('L-', 1, 4, 1000, null, null, 'note1');
  select bill_id into b2 from create_bill('L-', 2, 4, 500, null, null, null);
  select bill_id into b3 from create_bill('L-', 3, 4, 300, null, null, null);
  a := assign_bills('a3000000-0000-0000-0000-000000000001', array[b1,b2,b3], 'legacy');
  perform record_collection(jsonb_build_array(jsonb_build_object('bill_id', b1, 'amount', '1000.00')), null, 'upi', 'Sam', a, 'REF1', null, 'legacy-key-0001');   -- paid, item still open in legacy
  perform record_collection(jsonb_build_array(jsonb_build_object('bill_id', b2, 'amount', '100.00')), null, 'cash', 'Sam', a, null, null, 'legacy-key-0002');
  perform return_bill(b3, 'customer refused');
  perform record_handover(a, null, null, 100, 100, 0, 0, 'ok one');
  perform record_handover(a, null, null, 400, 300, 50, 20, 'short one');
  perform reverse_payment((select id from payments where bill_id = b2 and kind = 'payment'), 'legacy reversal');
end $$;
reset role;
SQL
echo "legacy rows: $($P -At -c "select (select count(*) from bills)||' bills, '||(select count(*) from payments)||' payments, '||(select count(*) from cash_handovers)||' handovers, '||(select count(*) from collection_assignment_items)||' items'")"
$P -f supabase/migrations/0003_salesperson_workflow.sql
chk() { local got; got="$($P -At -c "$2")"; if [ "$got" = "$3" ]; then echo "PASS: $1 ($got)"; else echo "FAIL: $1 expected [$3] got [$got]"; exit 1; fi; }
chk "bills preserved" "select count(*) from bills" 3
chk "payments preserved (payment+reversal+payment)" "select count(*) from payments" 3
chk "owner profile preserved, still owner, active" "select role||':'||active::text from profiles" "owner:true"
chk "paid bill's open item was closed as 'paid'" "select status||':'||release_reason from collection_assignment_items i join bills b on b.id=i.bill_id where b.bill_number='L-0001'" "closed:paid"
chk "returned item became released:returned" "select status||':'||release_reason||':'||(returned_at is not null)::text from collection_assignment_items i join bills b on b.id=i.bill_id where b.bill_number='L-0003'" "released:returned:true"
chk "still-outstanding item remains active" "select status from collection_assignment_items i join bills b on b.id=i.bill_id where b.bill_number='L-0002'" "active"
chk "bill numbers unchanged" "select string_agg(bill_number, ',' order by bill_number) from bills" "L-0001,L-0002,L-0003"
chk "legacy balances derive from ledger" "select string_agg(balance::text, ',' order by bill_number) from bill_balances" "0.00,500.00,300.00"
chk "legacy handovers mapped (resolved->confirmed, open->disputed)" "select string_agg(status, ',' order by created_at) from cash_handovers" "confirmed,disputed"
chk "legacy handover keeps its amounts" "select expected_amount||'/'||received_amount from cash_handovers order by created_at limit 1" "100.00/100.00"
chk "ledger now immutable" "select (select count(*) from pg_trigger where tgname='payments_immutable')" 1
# Data created by 0003 itself (a submitted assignment handover with verified cash + digital) BEFORE 0004 is applied.
$P <<'SQL'
set role authenticated; select set_config('request.jwt.claims','{"sub":"a1000000-0000-0000-0000-000000000001"}',false);
do $$ declare b uuid; a uuid; begin
  select bill_id into b from create_bill('N-', 1, 0, 800, null, null, null);
  a := assign_bills('a3000000-0000-0000-0000-000000000001', array[b], 'post-0003');
  perform record_collection(jsonb_build_array(jsonb_build_object('bill_id', b, 'amount', '300')), null, 'cash', 'o', a, null, null, 'legacy-key-0003x');
  perform record_collection(jsonb_build_array(jsonb_build_object('bill_id', b, 'amount', '200')), null, 'upi', 'o', a, null, null, 'legacy-key-0004x');
  perform record_handover('assignment', a, null, null, null, null, 300, 200, 'pre-0004 handover');
end $$;
SQL
$P -f supabase/migrations/0004_p0_remediation.sql
chk "0004: 0003-era handover got a membership list (cash 300 + digital 200)" "select count(*)||':'||sum(i.amount) from handover_items i join cash_handovers h on h.id=i.handover_id where h.notes='pre-0004 handover'" "2:500.00"
chk "0004: membership matches the stored snapshot channels" "select string_agg(i.channel||'='||i.amount, ',' order by i.channel) from handover_items i join cash_handovers h on h.id=i.handover_id where h.notes='pre-0004 handover'" "cash=300.00,digital=200.00"
chk "0004: legacy data untouched (bills / payments / owner)" "select (select count(*) from bills)||'/'||(select count(*) from payments where kind='payment')||'/'||(select count(*) from profiles where role='owner')" "4/4/1"
chk "0004: no function executable by anon/PUBLIC" "select count(*) from pg_proc p where p.pronamespace='public'::regnamespace and (has_function_privilege('public',p.oid,'execute') or has_function_privilege('anon',p.oid,'execute'))" 0
# End-to-end on the migrated database: reverse the cash payment, then confirm the reported totals -> must be flagged, not a clean zero.
$P <<'SQL'
set role authenticated; select set_config('request.jwt.claims','{"sub":"a1000000-0000-0000-0000-000000000001"}',false);
do $$ declare h uuid; p uuid; st text; begin
  select id into h from cash_handovers where notes='pre-0004 handover';
  select pa.id into p from payments pa join bills b on b.id=pa.bill_id where b.bill_number='N-1' and pa.method='cash' and pa.kind='payment';
  perform reverse_payment(p, 'post-migration reversal');
  begin st := confirm_handover(h, true, null, null, null); raise exception 'EXPECTED_REFUSAL_NOT_RAISED'; exception when others then if sqlerrm not like '%DISCREPANCY_REASON_REQUIRED%' then raise; end if; end;
  st := confirm_handover(h, true, null, null, 'migrated handover with a later reversal');
  if st <> 'disputed' then raise exception 'expected disputed, got %', st; end if;
end $$;
SQL
chk "0004: migrated handover handles a later reversal (disputed, cash_reversed 300, one open item)" "select status||':'||cash_reversed||':'||(select count(*) from reconciliation_items r where r.handover_id=h.id and r.status='open') from cash_handovers h where notes='pre-0004 handover'" "disputed:300.00:1"
# --- 0005 .. 0007 on top of the migrated legacy data: removing Customers must not change a single bill, balance or archive state.
BEFORE=$(psql -At -d "$DB" -c "select string_agg(bill_number||'='||balance||'='||is_archived, ',' order by bill_number) from bill_balances")
$P -f supabase/migrations/0005_audit_hardening.sql; $P -f supabase/migrations/0006_perf.sql; $P -f supabase/migrations/0007_remove_customers.sql
chk "0007: legacy bill balances and archive state unchanged" "select string_agg(bill_number||'='||balance||'='||is_archived, ',' order by bill_number) from bill_balances" "$BEFORE"
chk "0007: customers table, customer_id and the visibility flag are gone" "select (select count(*) from pg_class where relname='customers' and relnamespace='public'::regnamespace) + (select count(*) from information_schema.columns where table_schema='public' and column_name in ('customer_id','can_view_customer_balances'))" 0
chk "0007: no function executable by anon/PUBLIC" "select count(*) from pg_proc p where p.pronamespace='public'::regnamespace and (has_function_privilege('public',p.oid,'execute') or has_function_privilege('anon',p.oid,'execute'))" 0
echo "legacy migration check complete"

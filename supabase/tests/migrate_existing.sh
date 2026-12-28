#!/usr/bin/env bash
# Upgrade test: a v10 database (0001-0009) holding data is migrated with every later migration; all money figures and
# row counts must be identical afterwards. Drops/recreates $UPGRADE_DB (default collection_upgrade). Never point at real data.
set -euo pipefail
cd "$(dirname "$0")/../.."; DB="${UPGRADE_DB:-collection_upgrade}"
export PGOPTIONS="-c client_min_messages=warning"
psql -q -v ON_ERROR_STOP=1 -d postgres -c "drop database if exists $DB" -c "create database $DB"
P="psql -v ON_ERROR_STOP=1 -q -d $DB"
$P -f supabase/tests/stub_supabase.sql
for m in supabase/migrations/000[1-9]_*.sql; do $P -f "$m"; done
$P -f supabase/tests/sql/00_setup.sql >/dev/null
# A v10 database has no record_handover_once (0014): seed through record_handover, the client path of that version.
$P >/dev/null <<'SQL'
create or replace function t.handover(p_mode text, p_assignment uuid, p_salesperson uuid, p_from date, p_to date, p_date date,
  p_cash numeric, p_digital numeric, p_notes text, p_status text default 'submitted') returns uuid language sql as $f$
  select public.record_handover(p_mode, p_assignment, p_salesperson, p_from, p_to, p_date, p_cash, p_digital, p_notes, p_status) $f$;
SQL
$P -f supabase/tests/sql/20_workflow.sql >/dev/null 2>&1
snap() { psql -At -d "$DB" -c "select (select count(*)||':'||coalesce(sum(amount),0) from bills),(select count(*)||':'||coalesce(sum(amount),0) from payments),
  (select coalesce(sum(balance),0) from bill_balances),(select count(*) from collection_submissions),(select count(*) from collection_assignment_items),(select count(*) from cash_handovers),(select count(*) from audit_logs)"; }
before=$(snap)
for m in supabase/migrations/00[1-9][0-9]_*.sql; do echo "== apply $m"; $P -f "$m"; done
after=$(snap)
[ "$before" = "$after" ] && echo "PASS: data unchanged by upgrade ($after)" || { echo "FAIL: before=$before after=$after"; exit 1; }
[ "$(psql -At -d "$DB" -c "select has_function_privilege('authenticated','public.record_handover(text,uuid,uuid,date,date,date,numeric,numeric,text,text)','execute')")" = f ] \
  && echo "PASS: record_handover revoked by the upgrade" || { echo "FAIL: record_handover still executable"; exit 1; }

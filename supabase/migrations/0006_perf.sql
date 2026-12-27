-- =====================================================================================
-- 0006_perf.sql: performance only. ADDITIVE: no table, column, policy, trigger or existing function is changed.
--   1. owner_bill_totals(): one-row aggregate for the owner dashboard (replaces "download every bill and sum in the browser server").
--   2. indexes for the dashboard activity feed, bill audit trails and the Bills ilike search.
-- Security model is unchanged: the function is SECURITY INVOKER and reads the SECURITY INVOKER view bill_balances, so the caller's own
-- row-level security decides which bills are counted, exactly as it did for the old `select ... from bill_balances`.
-- =====================================================================================

-- ---- 1. Dashboard totals -------------------------------------------------------------
-- amount / collected / balance sums cover ALL bills the caller can see (paid ones included), as the dashboard always showed.
-- The two counts cover NON-archived bills only. Sums are returned as text so the app's money parser (fromDb) handles them exactly;
-- jsonb numbers would pass through a JS float. `is_archived is not true` mirrors the old JS `!r.is_archived` (null counts as active).
create or replace function public.owner_bill_totals() returns jsonb
language sql stable security invoker set search_path = public, pg_temp as $$
  select jsonb_build_object(
    'total_amount',      coalesce(sum(amount), 0)::text,
    'total_collected',   coalesce(sum(collected), 0)::text,
    'total_balance',     coalesce(sum(balance), 0)::text,
    'active_assigned',   count(*) filter (where is_archived is not true and assignment_id is not null),
    'active_unassigned', count(*) filter (where is_archived is not true and assignment_id is null))
  from public.bill_balances;
$$;
-- Same grant posture as every other function (0004 invariant: nothing executable by anon / PUBLIC).
revoke all on function public.owner_bill_totals() from public, anon;
grant execute on function public.owner_bill_totals() to authenticated;

-- ---- 2. Indexes ----------------------------------------------------------------------
-- Dashboard "recent activity": newest 10 audit rows for the business.
create index if not exists audit_logs_biz_created_idx on public.audit_logs (business_id, created_at desc);
-- Bill detail audit trail: audit_logs filtered by entity_id (bill + its payment ids).
create index if not exists audit_logs_entity_idx on public.audit_logs (entity_id);

-- Bills search uses `bill_number ilike '%text%'`, which a btree cannot serve. A trigram GIN index can.
-- The extension lives in the `extensions` schema when we create it (Supabase convention); if it is already installed somewhere else
-- (e.g. enabled from the dashboard), the index uses wherever it actually is.
create schema if not exists extensions;
create extension if not exists pg_trgm with schema extensions;
do $$
declare ext_schema text;
begin
  select n.nspname into ext_schema from pg_extension e join pg_namespace n on n.oid = e.extnamespace where e.extname = 'pg_trgm';
  execute format('create index if not exists bills_bill_number_trgm_idx on public.bills using gin (bill_number %I.gin_trgm_ops)', ext_schema);
end $$;

-- =====================================================================================
-- 0007_remove_customers.sql: remove the Customers feature entirely (the business's other billing software owns customers).
--
-- OBJECTS DROPPED
--   table      public.customers                       (with its RLS policy cust_sel, its grants and its (id, business_id) key)
--   constraint bills.bills_customer_biz_fk            (FK bills -> customers)
--   index      bills_customer_idx
--   column     bills.customer_id
--   column     salespersons.can_view_customer_balances (including its column grants)
--   function   create_customer(text,text,text,text,text)
--   function   update_customer(uuid,text,text,text,text,text)
--   function   set_bill_customer(uuid,uuid)
--   function   set_customer_visibility(uuid,boolean)
--   function   sp_customer_balances()
-- OBJECTS RECREATED (same signature, same SECURITY DEFINER + pinned search_path; CREATE OR REPLACE keeps their grants)
--   function   whoami()    without the 'can_view_customer_balances' key
--   function   sp_me()     without the 'can_view_customer_balances' key
--   view       bill_balances  DROPPED AND RECREATED without customer_id (Postgres cannot remove a view column with CREATE OR REPLACE).
--                             Same columns in the same order otherwise, security_invoker = true, same grants (captured and re-applied below).
--
-- NOT TOUCHED ON PURPOSE
--   audit_logs rows. The audit trail is append-only (0005: BEFORE UPDATE/DELETE and TRUNCATE triggers). Historical 'customer' /
--   'customer_set' / 'customer_visibility_*' entries stay as history; nothing can create new ones any more because the functions that
--   wrote them are gone.
--
-- Nothing is dropped with CASCADE: if something unexpected still depends on these objects the migration fails (and rolls back)
-- instead of silently removing it.
-- =====================================================================================
begin;

-- 1. Remember who may read bill_balances, so the recreated view gets exactly the same grants.
create temp table _bill_balances_acl on commit drop as
  select a.grantee, a.privilege_type, a.is_grantable
    from pg_class c, lateral aclexplode(c.relacl) a
   where c.oid = 'public.bill_balances'::regclass and a.grantee <> c.relowner;

drop view if exists public.bill_balances;

-- 2. Customer functions.
drop function if exists public.create_customer(text, text, text, text, text);
drop function if exists public.update_customer(uuid, text, text, text, text, text);
drop function if exists public.set_bill_customer(uuid, uuid);
drop function if exists public.set_customer_visibility(uuid, boolean);
drop function if exists public.sp_customer_balances();

-- 3. whoami() / sp_me() without the customer flag. Bodies are the current ones minus that one key.
create or replace function public.whoami() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('user_id', p.user_id, 'role', p.role, 'business_id', p.business_id, 'salesperson_id', p.salesperson_id,
     'active', (p.active and coalesce(s.active, true)), 'name', s.name)
   from profiles p left join salespersons s on s.id = p.salesperson_id and s.business_id = p.business_id
   where p.user_id = auth.uid() $$;

create or replace function public.sp_me() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform _need_sp();
  return (select jsonb_build_object('salesperson_id', s.id, 'name', s.name) from salespersons s where s.id = current_sp_id());
end $$;

-- 4. Tables and columns.
alter table public.bills drop constraint if exists bills_customer_biz_fk;
drop index if exists public.bills_customer_idx;
alter table public.bills drop column if exists customer_id;
drop table if exists public.customers;                      -- also removes policy cust_sel and the table's grants
alter table public.salespersons drop column if exists can_view_customer_balances;

-- 5. bill_balances again: identical to 0003's definition except for the removed customer_id column.
create view public.bill_balances with (security_invoker = true) as
select b.id as bill_id, b.business_id, b.bill_number, b.series_prefix, b.amount, b.bill_date, b.due_date,
  coalesce(p.net, 0)::numeric(14,2) as collected,
  (b.amount - coalesce(p.net, 0))::numeric(14,2) as balance,
  case when coalesce(p.net, 0) = 0 then 'unpaid' when (b.amount - p.net) <= 0 then 'paid' else 'partial' end as payment_status,
  case when (b.amount - coalesce(p.net, 0)) <= 0 then p.last_paid else null end as paid_date,
  case when (b.amount - coalesce(p.net, 0)) <= 0 then (p.last_paid + make_interval(months => bp.archive_retention_months))::date else null end as retention_until,
  (b.amount - coalesce(p.net, 0)) <= 0 as is_archived,
  a.assignment_id, a.salesperson_id
from bills b
join business_profiles bp on bp.id = b.business_id
left join lateral (
  select sum(case when x.kind = 'payment' then x.amount else -x.amount end) as net,
         max(x.payment_date) filter (where x.kind = 'payment' and not exists (select 1 from payments r where r.reverses_payment_id = x.id)) as last_paid
  from payments x where x.bill_id = b.id) p on true
left join lateral (
  select i.assignment_id, ca.salesperson_id
  from collection_assignment_items i join collection_assignments ca on ca.id = i.assignment_id
  where i.bill_id = b.id and i.released_at is null limit 1) a on true;

do $$
declare r record;
begin
  for r in select * from _bill_balances_acl loop
    execute format('grant %s on public.bill_balances to %s%s', r.privilege_type,
                   case when r.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(r.grantee)) end,
                   case when r.is_grantable then ' with grant option' else '' end);
  end loop;
end $$;

commit;

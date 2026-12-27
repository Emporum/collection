-- 0007_remove_customers: the feature is gone from the schema, and nothing else changed.
reset role;

-- ---------------------------------------------------------------- the objects are gone
do $$ begin
  perform t.ok(to_regclass('public.customers') is null, 'customers table no longer exists');
  perform t.ok(not exists (select 1 from pg_policies where policyname = 'cust_sel' or tablename = 'customers'), 'no customer policies remain');
  perform t.ok(not exists (select 1 from pg_class where relname = 'bills_customer_idx'), 'bills_customer_idx is gone');
  perform t.ok(not exists (select 1 from pg_constraint where conname = 'bills_customer_biz_fk'), 'bills -> customers foreign key is gone');
  perform t.ok(not exists (select 1 from pg_proc where pronamespace = 'public'::regnamespace
                           and proname in ('sp_customer_balances','create_customer','update_customer','set_bill_customer','set_customer_visibility')),
               'sp_customer_balances and the four owner customer functions no longer exist');
  perform t.ok(not exists (select 1 from information_schema.columns where table_schema = 'public' and column_name = 'customer_id'), 'no customer_id column anywhere (bills, bill_balances)');
  perform t.ok(not exists (select 1 from information_schema.columns where table_schema = 'public' and column_name = 'can_view_customer_balances'), 'salespersons.can_view_customer_balances is gone');
  perform t.ok(not exists (select 1 from pg_proc where pronamespace = 'public'::regnamespace and (prosrc ilike '%customer%' or proname ilike '%customer%')),
               'no remaining function body or name mentions customers');
  perform t.ok(not exists (select 1 from pg_trigger where not tgisinternal and pg_get_triggerdef(oid) ilike '%customer%'), 'no trigger mentions customers');
end $$;

-- ---------------------------------------------------------------- whoami() / sp_me(): same security properties, one key fewer
do $$ declare w pg_proc; m pg_proc; begin
  select * into w from pg_proc where oid = 'public.whoami()'::regprocedure;
  select * into m from pg_proc where oid = 'public.sp_me()'::regprocedure;
  perform t.ok(w.prosecdef and m.prosecdef, 'whoami and sp_me are still SECURITY DEFINER');
  perform t.ok(w.proconfig::text like '%search_path=public, pg_temp%' and m.proconfig::text like '%search_path=public, pg_temp%', 'search_path is still pinned on both');
  perform t.ok(w.provolatile = 's' and m.provolatile = 's', 'both are still STABLE');
  perform t.ok(has_function_privilege('authenticated', w.oid, 'execute') and has_function_privilege('authenticated', m.oid, 'execute'), 'authenticated can still execute both');
  perform t.ok(not has_function_privilege('anon', w.oid, 'execute') and not has_function_privilege('public', w.oid, 'execute')
               and not has_function_privilege('anon', m.oid, 'execute') and not has_function_privilege('public', m.oid, 'execute'), 'neither is executable by anon / PUBLIC');
end $$;
set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.ok((select array_agg(k order by k) from jsonb_object_keys(whoami()) k) = array['active','business_id','name','role','salesperson_id','user_id'],
               'whoami() returns exactly the same keys as before minus can_view_customer_balances');
  perform t.ok(whoami()->>'role' = 'owner' and (whoami()->>'active')::boolean, 'owner A still resolves as an active owner');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.ok((select array_agg(k order by k) from jsonb_object_keys(sp_me()) k) = array['name','salesperson_id'], 'sp_me() returns salesperson_id and name only');
  perform t.ok(whoami()->>'role' = 'salesperson', 'salesperson S1 still resolves as a salesperson');
end $$;
select t.claim('99999999-9999-9999-9999-999999999999');
do $$ begin perform t.ok(whoami() is null, 'a user with no profile still resolves to nothing'); end $$;
reset role;

-- ---------------------------------------------------------------- bill_balances: same shape minus customer_id, same security
do $$ begin
  perform t.ok((select array_agg(column_name::text order by ordinal_position) from information_schema.columns where table_schema = 'public' and table_name = 'bill_balances')
     = array['bill_id','business_id','bill_number','series_prefix','amount','bill_date','due_date','collected','balance','payment_status','paid_date','retention_until','is_archived','assignment_id','salesperson_id','route_id'],
     'bill_balances has the same columns in the same order, without customer_id');
  perform t.ok((select reloptions::text like '%security_invoker=true%' from pg_class where oid = 'public.bill_balances'::regclass), 'bill_balances is still security_invoker');
  perform t.ok(has_table_privilege('authenticated', 'public.bill_balances', 'select') and not has_table_privilege('authenticated', 'public.bill_balances', 'insert')
               and not has_table_privilege('authenticated', 'public.bill_balances', 'update') and not has_table_privilege('authenticated', 'public.bill_balances', 'delete'), 'authenticated: select only');
  perform t.ok(not has_table_privilege('anon', 'public.bill_balances', 'select'), 'anon still has no access');
end $$;

-- Same rows and totals as before: recompute every column from the base tables, independently of the view, and compare both ways.
create temp table _expected as
select b.id as bill_id, b.business_id, b.bill_number, b.amount,
       n.net as collected, b.amount - n.net as balance,
       case when n.net = 0 then 'unpaid' when b.amount - n.net <= 0 then 'paid' else 'partial' end as payment_status,
       (b.amount - n.net) <= 0 as is_archived,
       (select ca.salesperson_id from collection_assignment_items i join collection_assignments ca on ca.id = i.assignment_id where i.bill_id = b.id and i.released_at is null limit 1) as salesperson_id
from bills b
cross join lateral (select coalesce(sum(case when x.kind = 'payment' then x.amount else -x.amount end), 0) as net from payments x where x.bill_id = b.id) n;
do $$ declare missing int; extra int; begin
  select count(*) into missing from (select * from _expected except select bill_id, business_id, bill_number, amount, collected, balance, payment_status, is_archived, salesperson_id from bill_balances) z;
  select count(*) into extra   from (select bill_id, business_id, bill_number, amount, collected, balance, payment_status, is_archived, salesperson_id from bill_balances except select * from _expected) z;
  perform t.ok((select count(*) from bill_balances) = (select count(*) from bills) and (select count(*) from bills) > 0, 'bill_balances has exactly one row per bill');
  perform t.ok(missing = 0 and extra = 0, 'every row of bill_balances equals the independently recomputed values (amount, collected, balance, status, archive flag, assignee)');
  perform t.ok((select sum(amount) from bill_balances) = (select sum(amount) from bills), 'total of all bill amounts is unchanged');
  perform t.ok((select sum(collected) from bill_balances) = (select coalesce(sum(case when kind = 'payment' then amount else -amount end), 0) from payments), 'total collected equals the ledger');
end $$;
grant select on _expected to authenticated;
-- The dashboard aggregate still agrees with the base tables, per owner.
set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare r jsonb := owner_bill_totals(); begin
  perform t.ok((r->>'total_amount')::numeric = (select sum(amount) from _expected where business_id = 'a0000000-0000-0000-0000-000000000001')
     and (r->>'total_collected')::numeric = (select sum(collected) from _expected where business_id = 'a0000000-0000-0000-0000-000000000001')
     and (r->>'total_balance')::numeric = (select sum(balance) from _expected where business_id = 'a0000000-0000-0000-0000-000000000001'), 'owner A: owner_bill_totals() equals totals from the base tables');
  perform t.ok((r->>'active_assigned')::int = (select count(*) from _expected where business_id = 'a0000000-0000-0000-0000-000000000001' and not is_archived and salesperson_id is not null)
     and (r->>'active_unassigned')::int = (select count(*) from _expected where business_id = 'a0000000-0000-0000-0000-000000000001' and not is_archived and salesperson_id is null), 'owner A: assigned / unassigned counts match');
end $$;
-- Row-level security through the recreated view still isolates tenants and narrows salespeople.
select t.claim('b1000000-0000-0000-0000-000000000001');
do $$ begin perform t.ok(not exists (select 1 from bill_balances where business_id = 'a0000000-0000-0000-0000-000000000001'), 'owner B sees none of business A''s bills through bill_balances'); end $$;
select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.ok((select count(*) from bill_balances) = 0 and (select count(*) from _expected where salesperson_id = 'a3000000-0000-0000-0000-000000000001') > 0,
               'salesperson S1 still has no direct row access to bill_balances (they read their bills only through sp_* functions), even though bills are assigned to them');
  perform t.ok((select count(*) from sp_my_bills()) = (select count(*) from _expected e where e.salesperson_id = 'a3000000-0000-0000-0000-000000000001' and not e.is_archived), 'sp_my_bills() (which reads bill_balances) returns exactly S1''s active assigned bills');
end $$;
reset role;
set role anon;
do $$ begin perform t.err('select count(*) from bill_balances', 'permission denied', 'anon cannot read bill_balances'); end $$;
reset role;

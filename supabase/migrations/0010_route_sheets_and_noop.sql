-- 0010: complete route sheets and salesperson route totals (no 1,000-row truncation), inactive-route no-op,
-- consistent route -> bill lock order. Additive; 0001-0009 are unchanged.
begin;

-- Saving a bill with the route it already has is a no-op, even when that route is inactive. Moving a bill TO an inactive
-- route is still refused. The route row is locked before the bill row, the same order assign_bills_to_route uses.
create or replace function public.set_bill_route(p_bill_id uuid, p_route_id uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_old uuid; v_no text; v_active boolean;
begin
  if p_route_id is not null then
    select is_active into v_active from routes where id = p_route_id and business_id = v_biz for share;
  end if;
  select route_id, bill_number into v_old, v_no from bills where id = p_bill_id and business_id = v_biz for update;
  if not found then raise exception 'BILL_NOT_FOUND'; end if;
  if p_route_id is not distinct from v_old then return; end if;
  if p_route_id is not null and v_active is not true then raise exception 'INVALID_ROUTE'; end if;
  update bills set route_id = p_route_id, updated_at = now() where id = p_bill_id and business_id = v_biz;
  perform audit_event('bill', p_bill_id, 'route_changed', jsonb_build_object('route_id', v_old), jsonb_build_object('route_id', p_route_id, 'bill_number', v_no));
end $$;

-- One statement, one snapshot, one jsonb value: PostgREST's row cap cannot truncate it and rows always agree with totals.
-- Totals are ALWAYS over every qualifying bill. Above p_limit rows the list is withheld (too_large) instead of shortened.
-- SECURITY INVOKER: RLS applies; a salesperson (current_business_id() is null) gets nothing.
create function public.owner_route_sheet(p_route_id uuid, p_limit int default 10000) returns jsonb
language sql stable security invoker set search_path = public, pg_temp as $$
  with s as materialized (
    select bb.bill_id, bb.bill_number, bb.bill_date, bb.amount, bb.collected, bb.balance, bb.salesperson_id,
           sp.name as salesperson_name,
           coalesce((select sum(c.amount) from collection_submissions c where c.bill_id = bb.bill_id and c.status = 'pending'), 0)::numeric(14,2) as pending
      from bill_balances bb
      left join salespersons sp on sp.id = bb.salesperson_id
     where bb.business_id = current_business_id()
       and (bb.route_id = p_route_id or (p_route_id is null and bb.route_id is null))
       and not bb.is_archived and bb.balance > 0
  ), t as (
    select count(*) as n, coalesce(sum(amount), 0)::text as amount, coalesce(sum(collected), 0)::text as collected,
           coalesce(sum(balance), 0)::text as balance, coalesce(sum(pending), 0)::text as pending from s
  )
  select jsonb_build_object('bill_count', t.n, 'total_amount', t.amount, 'total_collected', t.collected,
    'total_balance', t.balance, 'total_pending', t.pending,
    'too_large', t.n > least(greatest(coalesce(p_limit, 10000), 1), 10000),
    'bills', case when t.n > least(greatest(coalesce(p_limit, 10000), 1), 10000) then '[]'::jsonb else
      (select coalesce(jsonb_agg(jsonb_build_object('bill_id', s.bill_id, 'bill_number', s.bill_number, 'bill_date', s.bill_date,
         'amount', s.amount::text, 'collected', s.collected::text, 'balance', s.balance::text, 'pending', s.pending::text,
         'salesperson_id', s.salesperson_id, 'salesperson_name', s.salesperson_name)
         order by s.bill_date, s.bill_number), '[]'::jsonb) from s) end)
    from t
$$;

-- Salesperson aggregates. Identity comes only from the session; only the caller's OPEN assignment items are visible.
create function public.sp_route_summary()
returns table(route_id uuid, name text, visit_weekday smallint, is_active boolean, unpaid_bills bigint, outstanding text, pending text)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_sp uuid := _need_sp();
begin
  return query
  select r.id, r.name, r.visit_weekday, r.is_active, count(*)::bigint, sum(bb.balance)::text,
         sum(_reserved(b.id))::numeric(14,2)::text
    from collection_assignment_items i
    join collection_assignments a on a.id = i.assignment_id
    join bills b on b.id = i.bill_id and b.business_id = a.business_id
    join bill_balances bb on bb.bill_id = b.id
    join routes r on r.id = b.route_id and r.business_id = b.business_id
   where a.salesperson_id = v_sp and a.business_id = current_sp_business_id() and i.released_at is null
     and not bb.is_archived and bb.balance > 0
   group by r.id, r.name, r.visit_weekday, r.is_active
   order by r.visit_weekday, r.name;
end $$;

create function public.sp_route_sheet(p_route_id uuid, p_limit int default 10000) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_sp uuid := _need_sp(); v_biz uuid := current_sp_business_id();
        v_limit int := least(greatest(coalesce(p_limit, 10000), 1), 10000); v jsonb;
begin
  with s as materialized (
    select b.id as bill_id, b.bill_number, b.bill_date, bb.amount, bb.collected, bb.balance,
           _reserved(b.id)::numeric(14,2) as pending, i.status = 'pending_return' as return_pending
      from collection_assignment_items i
      join collection_assignments a on a.id = i.assignment_id
      join bills b on b.id = i.bill_id and b.business_id = a.business_id
      join bill_balances bb on bb.bill_id = b.id
     where a.salesperson_id = v_sp and a.business_id = v_biz and i.released_at is null and b.route_id = p_route_id
       and not bb.is_archived and bb.balance > 0
  ), t as (
    select count(*) as n, coalesce(sum(amount), 0)::text as amount, coalesce(sum(collected), 0)::text as collected,
           coalesce(sum(balance), 0)::text as balance, coalesce(sum(pending), 0)::text as pending from s
  )
  select jsonb_build_object('bill_count', t.n, 'total_amount', t.amount, 'total_collected', t.collected,
    'total_balance', t.balance, 'total_pending', t.pending, 'too_large', t.n > v_limit,
    'bills', case when t.n > v_limit then '[]'::jsonb else
      (select coalesce(jsonb_agg(jsonb_build_object('bill_id', s.bill_id, 'bill_number', s.bill_number, 'bill_date', s.bill_date,
         'amount', s.amount::text, 'collected', s.collected::text, 'balance', s.balance::text, 'pending', s.pending::text,
         'return_pending', s.return_pending, 'available', greatest(s.balance - s.pending, 0)::text)
         order by s.bill_date, s.bill_number), '[]'::jsonb) from s) end)
    into v from t;
  return v;
end $$;

revoke all on function public.owner_route_sheet(uuid,int), public.sp_route_summary(), public.sp_route_sheet(uuid,int)
  from public, anon, authenticated, service_role;
grant execute on function public.owner_route_sheet(uuid,int), public.sp_route_summary(), public.sp_route_sheet(uuid,int) to authenticated;
commit;

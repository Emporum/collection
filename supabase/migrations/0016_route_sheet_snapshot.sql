-- 0016: the whole route sheet in ONE statement, for "Print all". The 1.1 print view read 1,000-bill chunks in separate
-- snapshots and compared only the count and four sums, so changes that cancel out (one bill paid, an equal backdated bill
-- added) produced a wrong sheet that passed. One STABLE function with one query per branch sees one snapshot.
-- Additive: the paged functions (0013) still serve the screen.
begin;
create function public.owner_route_sheet_all(p_route_id uuid) returns jsonb
language plpgsql stable security invoker set search_path = public, pg_temp as $$
declare v_biz uuid := current_business_id(); v jsonb;
begin
  if v_biz is null then raise exception 'NOT_AUTHORIZED'; end if;
  execute format($q$
    with s as materialized (
      select bb.bill_id, bb.bill_number, bb.bill_date, bb.amount, bb.collected, bb.balance, bb.salesperson_id
        from bill_balances bb
       where bb.business_id = $1 and %s and not bb.is_archived and bb.balance > 0
    ), pend as (select c.bill_id, sum(c.amount) as amount from collection_submissions c where c.business_id = $1 and c.status = 'pending' group by c.bill_id),
    k as (select s.*, coalesce(pend.amount, 0)::numeric(14,2) as pending, sp.name as salesperson_name
            from s left join pend on pend.bill_id = s.bill_id left join salespersons sp on sp.id = s.salesperson_id)
    select jsonb_build_object(
      'bills', coalesce(jsonb_agg(jsonb_build_object('bill_id', k.bill_id, 'bill_number', k.bill_number, 'bill_date', k.bill_date,
          'amount', k.amount::text, 'collected', k.collected::text, 'balance', k.balance::text, 'pending', k.pending::text,
          'salesperson_id', k.salesperson_id, 'salesperson_name', k.salesperson_name) order by k.bill_date, k.bill_number, k.bill_id), '[]'::jsonb),
      'has_more', false,
      'totals', jsonb_build_object('bill_count', count(*), 'total_amount', coalesce(sum(k.amount), 0)::text,
          'total_collected', coalesce(sum(k.collected), 0)::text, 'total_balance', coalesce(sum(k.balance), 0)::text,
          'total_pending', coalesce(sum(k.pending), 0)::numeric(14,2)::text))
      from k $q$, case when p_route_id is null then 'bb.route_id is null' else 'bb.route_id = $2' end)
    into v using v_biz, p_route_id;
  return v;
end $$;

-- Salesperson identity and business come only from the session, as sp_route_sheet_page.
create function public.sp_route_sheet_all(p_route_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_sp uuid := _need_sp(); v_biz uuid := current_sp_business_id(); v jsonb;
begin
  with s as materialized (
    select b.id as bill_id, b.bill_number, b.bill_date, bb.amount, bb.collected, bb.balance, i.status = 'pending_return' as return_pending
      from collection_assignment_items i
      join collection_assignments a on a.id = i.assignment_id
      join bills b on b.id = i.bill_id and b.business_id = a.business_id
      join bill_balances bb on bb.bill_id = b.id
     where a.salesperson_id = v_sp and a.business_id = v_biz and i.released_at is null and b.route_id = p_route_id
       and not bb.is_archived and bb.balance > 0
  ), pend as (
    select c.bill_id, sum(c.amount) as amount from collection_submissions c where c.business_id = v_biz and c.status = 'pending' group by c.bill_id
  ), k as (
    select s.*, coalesce(pend.amount, 0)::numeric(14,2) as pending from s left join pend on pend.bill_id = s.bill_id
  )
  select jsonb_build_object(
    'bills', (select coalesce(jsonb_agg(jsonb_build_object('bill_id', k.bill_id, 'bill_number', k.bill_number, 'bill_date', k.bill_date,
        'amount', k.amount::text, 'collected', k.collected::text, 'balance', k.balance::text, 'pending', k.pending::text,
        'return_pending', k.return_pending, 'available', greatest(k.balance - k.pending, 0)::text) order by k.bill_date, k.bill_number, k.bill_id), '[]'::jsonb) from k),
    'has_more', false,
    'totals', (select jsonb_build_object('bill_count', count(*), 'total_amount', coalesce(sum(k.amount), 0)::text,
        'total_collected', coalesce(sum(k.collected), 0)::text, 'total_balance', coalesce(sum(k.balance), 0)::text,
        'total_pending', coalesce(sum(k.pending), 0)::numeric(14,2)::text) from k))
    into v;
  return v;
end $$;

revoke all on function public.owner_route_sheet_all(uuid), public.sp_route_sheet_all(uuid) from public, anon, authenticated, service_role;
grant execute on function public.owner_route_sheet_all(uuid), public.sp_route_sheet_all(uuid) to authenticated;
commit;

-- 0013: keyset-paged route sheets with no bill ceiling. Additive: the 0010 functions stay (old app versions use them).
-- Order and cursor: (bill_date, bill_number, bill_id). No new index: bills_biz_route_idx (0009) serves the filter. Totals always cover every qualifying bill, never just the page.
begin;

-- SECURITY INVOKER, as owner_route_sheet: RLS applies and the business comes only from the session.
create function public.owner_route_sheet_page(p_route_id uuid, p_after_date date default null, p_after_number text default null,
  p_after_id uuid default null, p_limit int default 500, p_totals boolean default true) returns jsonb
language plpgsql stable security invoker set search_path = public, pg_temp as $$
declare v_biz uuid := current_business_id(); v_limit int := least(greatest(coalesce(p_limit, 500), 1), 1000);
  v_route text; v_after text := ''; v_rows jsonb; v_t jsonb; v_more boolean;
begin
  if v_biz is null then raise exception 'NOT_AUTHORIZED'; end if;
  -- Separate predicates so the composite index is usable in both cases.
  v_route := case when p_route_id is null then 'bb.route_id is null' else 'bb.route_id = $2' end;
  if p_after_id is not null then
    if p_after_date is null or p_after_number is null then raise exception 'INVALID_CURSOR'; end if;
    v_after := 'and (bb.bill_date, bb.bill_number, bb.bill_id) > ($3, $4, $5)';
  end if;
  execute format($q$
    with p as materialized (
      select bb.bill_id, bb.bill_number, bb.bill_date, bb.amount, bb.collected, bb.balance, bb.salesperson_id
        from bill_balances bb
       where bb.business_id = $1 and %s and not bb.is_archived and bb.balance > 0 %s
       order by bb.bill_date, bb.bill_number, bb.bill_id limit $6 + 1
    ), k as (select * from p order by bill_date, bill_number, bill_id limit $6)
    select coalesce(jsonb_agg(jsonb_build_object('bill_id', k.bill_id, 'bill_number', k.bill_number, 'bill_date', k.bill_date,
             'amount', k.amount::text, 'collected', k.collected::text, 'balance', k.balance::text,
             'pending', coalesce((select sum(c.amount) from collection_submissions c where c.bill_id = k.bill_id and c.status = 'pending'), 0)::numeric(14,2)::text,
             'salesperson_id', k.salesperson_id, 'salesperson_name', sp.name) order by k.bill_date, k.bill_number, k.bill_id), '[]'::jsonb),
           (select count(*) from p) > $6
      from k left join salespersons sp on sp.id = k.salesperson_id $q$, v_route, v_after)
    into v_rows, v_more using v_biz, p_route_id, p_after_date, p_after_number, p_after_id, v_limit;
  if p_totals then
    execute format($q$
      with s as (select bb.bill_id, bb.amount, bb.collected, bb.balance from bill_balances bb
                  where bb.business_id = $1 and %s and not bb.is_archived and bb.balance > 0),
      pend as (select c.bill_id, sum(c.amount) as amount from collection_submissions c where c.business_id = $1 and c.status = 'pending' group by c.bill_id)
      select jsonb_build_object('bill_count', count(*), 'total_amount', coalesce(sum(s.amount), 0)::text,
        'total_collected', coalesce(sum(s.collected), 0)::text, 'total_balance', coalesce(sum(s.balance), 0)::text,
        'total_pending', coalesce(sum(pend.amount), 0)::numeric(14,2)::text)
        from s left join pend on pend.bill_id = s.bill_id $q$, v_route)
      into v_t using v_biz, p_route_id;
  end if;
  return jsonb_build_object('bills', v_rows, 'has_more', v_more, 'totals', v_t);
end $$;

-- Salesperson identity and business come only from the session; only the caller's open assignment items are visible.
create function public.sp_route_sheet_page(p_route_id uuid, p_after_date date default null, p_after_number text default null,
  p_after_id uuid default null, p_limit int default 500, p_totals boolean default true) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_sp uuid := _need_sp(); v_biz uuid := current_sp_business_id();
  v_limit int := least(greatest(coalesce(p_limit, 500), 1), 1000); v jsonb;
begin
  if p_after_id is not null and (p_after_date is null or p_after_number is null) then raise exception 'INVALID_CURSOR'; end if;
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
  ), p as materialized (
    select * from s where p_after_id is null or (s.bill_date, s.bill_number, s.bill_id) > (p_after_date, p_after_number, p_after_id)
     order by s.bill_date, s.bill_number, s.bill_id limit v_limit + 1
  ), k as (
    select p.*, coalesce(pend.amount, 0)::numeric(14,2) as pending from p left join pend on pend.bill_id = p.bill_id
     order by p.bill_date, p.bill_number, p.bill_id limit v_limit
  )
  select jsonb_build_object(
    'bills', (select coalesce(jsonb_agg(jsonb_build_object('bill_id', k.bill_id, 'bill_number', k.bill_number, 'bill_date', k.bill_date,
        'amount', k.amount::text, 'collected', k.collected::text, 'balance', k.balance::text, 'pending', k.pending::text,
        'return_pending', k.return_pending, 'available', greatest(k.balance - k.pending, 0)::text) order by k.bill_date, k.bill_number, k.bill_id), '[]'::jsonb) from k),
    'has_more', (select count(*) from p) > v_limit,
    'totals', case when p_totals then (select jsonb_build_object('bill_count', count(*), 'total_amount', coalesce(sum(s.amount), 0)::text,
        'total_collected', coalesce(sum(s.collected), 0)::text, 'total_balance', coalesce(sum(s.balance), 0)::text,
        'total_pending', coalesce(sum(pend.amount), 0)::numeric(14,2)::text) from s left join pend on pend.bill_id = s.bill_id) end)
    into v;
  return v;
end $$;

revoke all on function public.owner_route_sheet_page(uuid,date,text,uuid,int,boolean), public.sp_route_sheet_page(uuid,date,text,uuid,int,boolean)
  from public, anon, authenticated, service_role;
grant execute on function public.owner_route_sheet_page(uuid,date,text,uuid,int,boolean), public.sp_route_sheet_page(uuid,date,text,uuid,int,boolean) to authenticated;
commit;

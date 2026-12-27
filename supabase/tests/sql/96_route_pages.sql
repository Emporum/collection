-- 0013: 11,315 unpaid bills on one route, walked page by page and compared with the base tables.
set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$
declare r uuid; ids uuid[] := '{}'; b uuid; i int;
begin
  r := create_route('Stress route', 3::smallint);
  for i in 1..11315 loop
    select bill_id into b from create_bill('ST-', i, 6, 100, current_date - (i % 40), null, null, r); ids := ids || b;
  end loop;
  for i in 0..9 loop perform assign_bills(case when i < 6 then 'a3000000-0000-0000-0000-000000000001' else 'a3000000-0000-0000-0000-000000000003' end::uuid, ids[i*500+1 : (i+1)*500], null); end loop;
  for i in 0..2 loop perform record_collection((select jsonb_agg(jsonb_build_object('bill_id', x, 'amount', '12.50')) from unnest(ids[i*100+1 : (i+1)*100]) x), null, 'cash', null, null, null, null, 'stress-pay-000' || i); end loop;
  perform t.put('st', r::text);
end $$;
select t.claim('a2000000-0000-0000-0000-000000000001');
select count(submit_collection(x.bill_id, 7.25, 'cash', null, null, null, 'stress-pend-' || x.bill_id))
  from (select bill_id from sp_my_bills() where bill_number like 'ST-%' order by bill_number limit 150) x;

create temp table walk(n serial, bill_id uuid, bill_date date, bill_number text, balance numeric, pending numeric);
create function pg_temp.walk(fn text, r uuid, size int) returns int language plpgsql as $$
declare p jsonb; d date; num text; id uuid; pages int := 0;
begin
  delete from walk;
  loop
    execute format('select %I($1,$2,$3,$4,$5,false)', fn) into p using r, d, num, id, size;
    insert into walk(bill_id, bill_date, bill_number, balance, pending)
      select (e->>'bill_id')::uuid, (e->>'bill_date')::date, e->>'bill_number', (e->>'balance')::numeric, (e->>'pending')::numeric
        from jsonb_array_elements(p->'bills') with ordinality as x(e, o) order by o;
    pages := pages + 1;
    exit when not (p->>'has_more')::boolean;
    select w.bill_date, w.bill_number, w.bill_id into d, num, id from walk w order by w.n desc limit 1;
  end loop;
  return pages;
end $$;

reset role;
create temp table truth as select b.id as bill_id, b.amount - coalesce((select sum(case when kind = 'payment' then p.amount else -p.amount end) from payments p where p.bill_id = b.id), 0) as balance,
  coalesce((select sum(amount) from collection_submissions c where c.bill_id = b.id and c.status = 'pending'), 0) as pending
  from bills b where b.route_id = t.get('st')::uuid;
grant select on truth to authenticated;
set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$
declare r uuid := t.get('st')::uuid; pages int; s jsonb;
begin
  pages := pg_temp.walk('owner_route_sheet_page', r, 1000);
  perform t.ok(pages = 12 and (select count(*) = 11315 and count(distinct bill_id) = 11315 from walk), 'owner: 11315 bills in 12 pages, no duplicates');
  perform t.ok(not exists (select bill_id from truth except select bill_id from walk), 'owner: no bill missing');
  perform t.ok((select count(*) = 0 from (select (bill_date, bill_number, bill_id) <= lag((bill_date, bill_number, bill_id)) over (order by n) as bad from walk) q where bad), 'owner: strictly oldest first across pages');
  s := owner_route_sheet_page(r)->'totals';
  perform t.ok((s->>'bill_count')::int = 11315 and (s->>'total_balance')::numeric = (select sum(balance) from truth)
    and (s->>'total_pending')::numeric = (select sum(pending) from truth) and (s->>'total_collected')::numeric = 3750
    and (s->>'total_amount')::numeric = 1131500 and (select sum(balance) from walk) = (select sum(balance) from truth), 'owner: totals match the base tables');
  perform t.ok(pg_temp.walk('owner_route_sheet_page', r, 500) = 23 and (select count(distinct bill_id) = 11315 from walk), 'owner: same result with 500-row pages');
  perform t.err(format('select owner_route_sheet_page(%L, null, null, %L)', r, r), 'INVALID_CURSOR', 'partial cursor refused');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000001');
do $$
declare r uuid := t.get('st')::uuid; s jsonb;
begin
  perform pg_temp.walk('sp_route_sheet_page', r, 1000);
  s := sp_route_sheet_page(r)->'totals';
  perform t.ok((select count(*) = 3000 and count(distinct bill_id) = 3000 from walk) and (s->>'bill_count')::int = 3000, 'salesperson 1: exactly the 3000 assigned bills');
  perform t.ok((s->>'total_pending')::numeric = 1087.50 and (select sum(pending) from walk) = 1087.50, 'salesperson 1: pending totals');
  perform t.err($q$select owner_route_sheet_page(null)$q$, 'NOT_AUTHORIZED', 'salesperson cannot read the owner sheet');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000003');
do $$
begin
  perform pg_temp.walk('sp_route_sheet_page', t.get('st')::uuid, 1000);
  perform t.ok((select count(*) = 2000 and min(bill_number) > 'ST-003000' from walk), 'salesperson 3: only their own 2000 bills');
end $$;
select t.claim('b1000000-0000-0000-0000-000000000001');
select t.ok((owner_route_sheet_page(t.get('st')::uuid)->'totals'->>'bill_count')::int = 0, 'another business sees nothing');
reset role; set role anon;
select t.err($q$select owner_route_sheet_page(null)$q$, 'permission denied', 'anon refused (owner)');
select t.err($q$select sp_route_sheet_page(null)$q$, 'permission denied', 'anon refused (salesperson)');
reset role;

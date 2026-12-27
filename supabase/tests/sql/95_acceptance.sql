-- End-to-end acceptance scenario (release prompt, section 11) through the real RPCs, as the real roles,
-- followed by regressions for 0010-0012. Needs only 00_setup.sql.
set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$
declare r uuid; ids uuid[] := '{}'; b uuid; i int; s jsonb;
begin
  r := create_route('Jayanagar', 1::smallint);                                                             -- 1
  for i in 1..10 loop select bill_id into b from create_bill('JN-', i, 3, 1000, null, null, null, r); ids := ids || b; end loop;   -- 2
  perform assign_bills('a3000000-0000-0000-0000-000000000001', ids, 'Monday');                             -- 3
  perform t.put('r', r::text); perform t.put('ids', array_to_string(ids, ','));
  s := owner_route_sheet(r);
  perform t.ok((s->>'bill_count')::int = 10 and (s->>'total_balance')::numeric = 10000, 'E2E 1-3: Monday route with 10 assigned bills, 10000 outstanding');
end $$;

select t.claim('a2000000-0000-0000-0000-000000000001');
do $$
declare r uuid := t.get('r')::uuid; ids uuid[] := string_to_array(t.get('ids'), ',')::uuid[]; s jsonb; i int;
begin
  s := sp_route_sheet(r);
  perform t.ok((s->>'bill_count')::int = 10, 'E2E 4: salesperson A sees the route with 10 bills');
  for i in 1..4 loop perform submit_collection(ids[i], 250, 'cash', null, null, null, 'e2e-partial-' || i); end loop;           -- 5
  perform t.ok((submit_collection(ids[1], 250, 'cash', null, null, null, 'e2e-partial-1')->>'result') = 'duplicate', 'E2E 5: a retried submission is not recorded twice');
  s := sp_route_sheet(r);
  perform t.ok((s->>'total_pending')::numeric = 1000 and (s->>'total_balance')::numeric = 10000, 'E2E 5: pending is separate and does not reduce the verified balance');
  perform t.ok((select outstanding::numeric = 10000 and pending::numeric = 1000 and unpaid_bills = 10 from sp_route_summary() where route_id = r), 'E2E 5: salesperson route summary matches');
end $$;

select t.claim('a1000000-0000-0000-0000-000000000001');
do $$
declare r uuid := t.get('r')::uuid; x record; s jsonb; b uuid; i int; ids uuid[] := string_to_array(t.get('ids'), ',')::uuid[];
begin
  for x in select id from collection_submissions where bill_id = any(ids) and status = 'pending' loop perform verify_submission(x.id); end loop;  -- 6
  s := owner_route_sheet(r);
  perform t.ok((s->>'total_collected')::numeric = 1000 and (s->>'total_balance')::numeric = 9000 and (s->>'total_pending')::numeric = 0, 'E2E 6-7: verified collections and remaining outstanding');
  for i in 11..15 loop perform create_bill('JN-', i, 3, 500, null, null, null, r); end loop;                -- 8
  s := owner_route_sheet(r);
  perform t.ok((s->>'bill_count')::int = 15 and (s->>'total_balance')::numeric = 11500, 'E2E 8-9: new bills join; older unpaid bills remain');
  perform reassign_bill(ids[5], 'a3000000-0000-0000-0000-000000000002', 'area change');                    -- 10
end $$;

select t.claim('a2000000-0000-0000-0000-000000000001');
do $$
declare r uuid := t.get('r')::uuid; ids uuid[] := string_to_array(t.get('ids'), ',')::uuid[]; s jsonb;
begin
  perform t.err(format('select submit_collection(%L,10,%L,null,null,null,%L)', ids[5], 'cash', 'e2e-old-holder'), 'NOT_ASSIGNED', 'E2E 11: salesperson A can no longer collect the moved bill');
  s := sp_route_sheet(r);
  perform t.ok((s->>'bill_count')::int = 9 and not exists (select 1 from jsonb_array_elements(s->'bills') e where e->>'bill_id' = ids[5]::text), 'E2E 13: A sees only current bills');
end $$;

select t.claim('a2000000-0000-0000-0000-000000000002');
do $$
declare r uuid := t.get('r')::uuid; ids uuid[] := string_to_array(t.get('ids'), ',')::uuid[]; s jsonb;
begin
  perform t.ok((submit_collection(ids[5], 100, 'upi', null, null, null, 'e2e-new-holder')->>'result') = 'created', 'E2E 12: salesperson B can collect it');
  s := sp_route_sheet(r);
  perform t.ok((s->>'bill_count')::int = 1 and s->'bills'->0->>'bill_id' = ids[5]::text, 'E2E 13: B sees only that bill');
  perform t.ok((select unpaid_bills = 1 and outstanding::numeric = 1000 from sp_route_summary() where route_id = r), 'E2E 13: B summary counts only own bills');
  perform t.ok((owner_route_sheet(r)->>'bill_count')::int = 0, 'a salesperson gets nothing from the owner sheet');
end $$;

select t.claim('a1000000-0000-0000-0000-000000000001');
do $$
declare r uuid := t.get('r')::uuid; other uuid; off uuid; ids uuid[] := string_to_array(t.get('ids'), ',')::uuid[]; s jsonb; n bigint;
begin
  s := owner_route_sheet(r);
  perform t.ok((select unpaid_bills = 15 and outstanding::numeric = (s->>'total_balance')::numeric from route_summary() where route_id = r), 'E2E 14: route summary equals the sheet');
  perform t.ok((s->>'bill_count')::int = jsonb_array_length(s->'bills') and (select sum((e->>'balance')::numeric) from jsonb_array_elements(s->'bills') e) = (s->>'total_balance')::numeric,
    'E2E 15: the printable sheet holds every bill and its totals agree');
  perform update_route(r, 'Jayanagar', 1::smallint, false);                                                  -- 16
  perform t.ok((owner_route_sheet(r)->>'bill_count')::int = 15, 'E2E 17: bills stay readable on the inactive route');
  perform t.err(format('select * from create_bill(%L,99,0,1,null,null,null,%L)', 'JN-', r), 'INVALID_ROUTE', 'E2E 18: no new bills on an inactive route');

  select count(*) into n from audit_logs where entity_id = ids[1] and action = 'route_changed';
  perform set_bill_route(ids[1], r);
  perform t.ok((select count(*) from audit_logs where entity_id = ids[1] and action = 'route_changed') = n, 'saving the unchanged inactive route is a silent no-op');
  other := create_route('Other active', 2::smallint); off := create_route('Other inactive', 2::smallint); perform update_route(off, 'Other inactive', 2::smallint, false);
  perform t.err(format('select set_bill_route(%L,%L)', ids[1], off), 'INVALID_ROUTE', 'moving to a different inactive route is refused');
  perform set_bill_route(ids[1], other);
  perform t.ok((select route_id = other from bills where id = ids[1]), 'moving to an active route works');
  perform t.err(format('select set_bill_route(%L,%L)', ids[1], r), 'INVALID_ROUTE', 'moving back onto an inactive route is refused');
end $$;

select t.claim('b1000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.ok((owner_route_sheet(t.get('r')::uuid)->>'bill_count')::int = 0, 'owner B sees nothing of owner A''s route');
  perform t.err(format('select set_bill_route(%L,null)', split_part(t.get('ids'), ',', 2)), 'BILL_NOT_FOUND', 'owner B cannot move owner A''s bill');
  perform t.ok((select count(*) from owner_open_item_counts()) = 0 and owner_payments_net(today_ist_probe.d)::numeric = 0, 'owner B aggregates exclude owner A')
    from (select (now() at time zone 'Asia/Kolkata')::date as d) today_ist_probe;
end $$;

-- ---- More than 1,000 rows: nothing may be dropped.
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$
declare r uuid; ids uuid[] := '{}'; b uuid; i int; s jsonb; asg uuid;
begin
  r := create_route('Big route', 6::smallint);
  for i in 1..1205 loop select bill_id into b from create_bill('BIG-', i, 5, 10, null, null, null, r); ids := ids || b; end loop;
  for i in 0..2 loop asg := assign_bills('a3000000-0000-0000-0000-000000000003', ids[i*500+1 : least((i+1)*500, 1205)], null); end loop;
  perform t.ok((select reference ~ '^A-[0-9]{6}-[0-9a-f]{12}$' from collection_assignments where id = asg), 'assignment references carry 12 hex digits');
  s := owner_route_sheet(r);
  perform t.ok((s->>'bill_count')::int = 1205 and jsonb_array_length(s->'bills') = 1205 and (s->>'total_balance')::numeric = 12050, 'owner sheet returns all 1205 bills');
  s := owner_route_sheet(r, 100);
  perform t.ok((s->>'too_large')::boolean and jsonb_array_length(s->'bills') = 0 and (s->>'total_balance')::numeric = 12050, 'over the limit: list withheld, totals still complete');
  perform t.ok((select open_items = 1205 from owner_open_item_counts() where salesperson_id = 'a3000000-0000-0000-0000-000000000003'), 'open item counts are not row-capped');
  -- 1,100 payments on one day
  for i in 0..5 loop
    perform record_collection((select jsonb_agg(jsonb_build_object('bill_id', x, 'amount', '1.25')) from unnest(ids[i*200+1 : least((i+1)*200, 1100)]) x), null, 'cash', null, null, null, null, 'bulk-pay-000' || i);
  end loop;
  perform t.ok(owner_payments_net((now() at time zone 'Asia/Kolkata')::date)::numeric
    = (select sum(case when kind = 'payment' then amount else -amount end) from payments where payment_date = (now() at time zone 'Asia/Kolkata')::date), 'daily collection total is exact beyond 1000 payments');
  perform t.put('big', r::text);
end $$;
select t.claim('a2000000-0000-0000-0000-000000000003');
do $$
declare r uuid := t.get('big')::uuid; s jsonb;
begin
  s := sp_route_sheet(r);
  perform t.ok((s->>'bill_count')::int = 1205 and jsonb_array_length(s->'bills') = 1205 and (s->>'total_collected')::numeric = 1375, 'salesperson sheet returns all 1205 bills');
  perform t.ok((select unpaid_bills = 1205 and outstanding::numeric = 10675 from sp_route_summary() where route_id = r), 'salesperson aggregation covers all 1205 bills');
end $$;

-- ---- Privileges and bounds.
select t.err($q$select consume_rate_limit('login:abcdefgh', 1, 60)$q$, 'permission denied', 'clients cannot touch rate limits');
select t.err($q$select * from rate_limits$q$, 'permission denied', 'clients cannot read rate limits');
select t.err(format('select request_return(%L, repeat(%L, 1001))', (select bill_id from sp_my_bills() limit 1), 'x'), '_len_chk', 'free text is bounded even for direct API calls');
select t.claim('a1000000-0000-0000-0000-000000000001');
select t.err($q$select sp_route_summary()$q$, 'NOT_AUTHORIZED', 'owner is not a salesperson');
reset role;
set role anon;
select t.claim(null);
select t.err($q$select owner_route_sheet(null)$q$, 'permission denied', 'anon cannot read sheets');
select t.err($q$select sp_route_sheet('00000000-0000-0000-0000-000000000001')$q$, 'permission denied', 'anon cannot read salesperson sheets');
reset role;
set role service_role;
select t.ok(consume_rate_limit('test:abcdefgh', 2, 60) and consume_rate_limit('test:abcdefgh', 2, 60) and not consume_rate_limit('test:abcdefgh', 2, 60), 'rate limit allows the maximum then refuses');
select reset_rate_limit('test:abcdefgh');
select t.ok(consume_rate_limit('test:abcdefgh', 2, 60), 'reset clears the window');
reset role;

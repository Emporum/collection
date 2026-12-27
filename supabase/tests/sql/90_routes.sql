-- Route ownership, creation, assignment, summaries, and read-only salesperson access.
set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$
declare r uuid; disposable uuid; inactive uuid; old_route uuid; old_bill uuid; foreign_route uuid; b1 uuid; b2 uuid; b3 uuid; before_count int; got int; sm record;
begin
  r := create_route('North Loop', 1::smallint);
  perform t.ok((select name = 'North Loop' and visit_weekday = 1 and is_active from routes where id = r), 'owner creates a route');
  perform t.ok(to_regprocedure('public.create_bill(text,bigint,integer,numeric,date,date,text)') is null, 'old create_bill signature is removed');
  perform t.ok(not has_function_privilege('anon', 'public.create_route(text,smallint)', 'execute') and not has_function_privilege('anon', 'public.assign_bills_to_route(uuid[],uuid)', 'execute'), 'route RPCs are not executable by anon or PUBLIC');
  perform t.ok(exists(select 1 from route_summary() where route_id is null and unpaid_bills = 0), 'route_summary includes the empty No route bucket');
  perform t.ok(not exists(select 1 from pg_proc p where p.oid in ('public.create_route(text,smallint)'::regprocedure, 'public.update_route(uuid,text,smallint,boolean)'::regprocedure, 'public.delete_route(uuid)'::regprocedure, 'public.set_bill_route(uuid,uuid)'::regprocedure, 'public.assign_bills_to_route(uuid[],uuid)'::regprocedure) and p.prosecdef and not coalesce(p.proconfig @> array['search_path=public, pg_temp'], false)), 'every route SECURITY DEFINER RPC pins search_path');
  perform t.err($q$insert into routes(business_id,name,visit_weekday) values ('a0000000-0000-0000-0000-000000000001','Direct write',1)$q$, 'permission denied', 'route table denies direct owner writes');
  select create_route('Disposable', 5::smallint) into disposable;
  perform delete_route(disposable);
  perform t.ok(exists(select 1 from audit_logs where entity_type='route' and entity_id=disposable and action='deleted'), 'route deletion audit logged');
  perform t.err($q$select create_route('north loop', 2::smallint)$q$, 'DUPLICATE_ROUTE_NAME', 'route names are unique case-insensitively');
  perform t.err($q$select create_route('Bad weekday', 0::smallint)$q$, 'INVALID_WEEKDAY', 'weekday zero rejected');
  perform t.err($q$select create_route('Bad weekday', 8::smallint)$q$, 'INVALID_WEEKDAY', 'weekday eight rejected');

  select create_route('Inactive', 2::smallint) into inactive;
  select create_route('Historical', 3::smallint) into old_route;
  select bill_id into old_bill from create_bill('OLD-', 1, 0, 50, null, null, null, old_route);
  perform update_route(old_route, 'Historical', 3::smallint, false);
  perform t.ok((select route_id = old_route from bill_balances where bill_id = old_bill), 'old bills remain readable on a route after it is deactivated');
  perform update_route(inactive, 'Inactive', 2::smallint, false);
  perform t.err(format('select * from create_bill(%L,1,0,100,null,null,null,%L)', 'ROUTE-', inactive), 'INVALID_ROUTE', 'inactive route cannot be used for a new bill');
  perform t.err($q$select * from create_bill('NULL-',1,0,100,null,null,null,null)$q$, 'INVALID_ROUTE', 'new bill rejects null route');

  foreign_route := 'b9000000-0000-0000-0000-000000000001';
  perform t.err(format('select * from create_bill(%L,1,0,100,null,null,null,%L)', 'FOREIGN-', foreign_route), 'INVALID_ROUTE', 'new bill rejects another business route');
  perform t.err(format('select update_route(%L,%L,1::smallint,true)', foreign_route, 'Intrusion'), 'ROUTE_NOT_FOUND', 'owner A cannot alter owner B route');
  perform t.ok((select count(*) = 0 from routes where id = foreign_route), 'owner A cannot read owner B route');

  select bill_id into b1 from create_bill('RT-', 1, 0, 100, null, null, null, r);
  select bill_id into b2 from create_bill('RT-', 2, 0, 200, null, null, null, r);
  select bill_id into b3 from create_bill('RT-', 3, 0, 300, null, null, null, r);
  perform t.err(format('select delete_route(%L)', r), 'ROUTE_HAS_BILLS', 'delete is blocked when bills reference a route');
  perform t.err(format('select set_bill_route(%L,%L)', b1, inactive), 'INVALID_ROUTE', 'inactive route cannot receive an existing bill');
  perform t.err(format('select assign_bills_to_route(array[%L]::uuid[],%L)', b1, inactive), 'INVALID_ROUTE', 'inactive route cannot receive a bulk assignment');
end $$;

-- Continue with the active route and all-or-nothing route assignment.
do $$
declare sm record; r uuid; route_two uuid; b1 uuid; b2 uuid; b_other uuid; n int; cols text[]; filtered uuid[]; handout uuid;
begin
  select id into r from routes where business_id = current_business_id() and name = 'North Loop';
  select bill_id into b1 from create_bill('RB-', 1, 0, 100, null, null, null, r);
  select bill_id into b2 from create_bill('RB-', 2, 0, 200, null, null, null, r);
  select create_route('South', 4::smallint) into route_two;
  select bill_id into b_other from create_bill('RC-', 1, 0, 150, null, null, null, route_two);
  perform t.err(format('select assign_bills_to_route(array[%L,%L]::uuid[],%L)', b1, 'b0000000-0000-0000-0000-000000000099', r), 'BILL_NOT_FOUND_OR_NOT_OWNED', 'bulk route assignment rejects foreign/missing id atomically');
  perform t.ok((select route_id = r from bills where id = b1), 'failed bulk assignment leaves first bill unchanged');
  n := assign_bills_to_route(array[b1,b2], r);
  perform t.ok(n = 2, 'bulk route assignment accepts a valid set');
  perform t.err(format('select assign_bills_to_route(array( select gen_random_uuid() from generate_series(1,501)),%L)', r), 'ROUTE_ASSIGNMENT_LIMIT_500', 'bulk route assignment is capped at 500');
  perform t.ok((select count(*) = 2 from audit_logs where entity_type = 'bill' and action = 'route_changed' and entity_id in (b1,b2)), 'bulk route changes are audit logged');
  perform assign_bills('a3000000-0000-0000-0000-000000000001', array[b1], 'route test salesperson');
  select array_agg(bill_id order by bill_number) into filtered from bill_balances where route_id = r and not is_archived and balance > 0 and assignment_id is null;
  handout := assign_bills('a3000000-0000-0000-0000-000000000002', filtered, 'route-filtered handout');
  perform t.ok((select count(*) = cardinality(filtered) from collection_assignment_items where assignment_id = handout), 'route-filtered IDs create one handout containing all matching unassigned bills');
  perform t.ok(not exists(select 1 from collection_assignment_items i join bills b on b.id=i.bill_id where i.assignment_id=handout and b.route_id is distinct from r), 'route-filtered handout contains no bills from another route');
  perform t.ok((select count(*) = 0 from bill_balances where route_id = 'b9000000-0000-0000-0000-000000000001'), 'another business route id returns no bills');
  perform t.err(format('select assign_bills(%L,array[%L,%L]::uuid[],null)', 'a3000000-0000-0000-0000-000000000002', b1, b_other), 'ALREADY_ASSIGNED', 'already-assigned bill keeps existing error');
  perform t.ok((select assignment_id is null from bill_balances where bill_id = b_other), 'failed handout does not partially assign the other bill');
  select * into sm from route_summary() where route_id = r;
  perform t.ok(sm.unpaid_bills = (select count(*) from bill_balances where route_id = r and not is_archived and balance > 0), 'route summary count matches bill_balances');
  perform t.ok(sm.outstanding::numeric = (select coalesce(sum(balance),0) from bill_balances where route_id = r and not is_archived and balance > 0), 'route summary outstanding matches bill_balances');
  perform t.ok(exists(select 1 from route_summary() where route_id = (select id from routes where name='Historical')), 'inactive routes with unpaid bills remain in route summary');
  perform set_bill_route(b2, null);
  select * into sm from route_summary() where route_id is null;
  perform t.ok(sm.unpaid_bills = (select count(*) from bill_balances where route_id is null and not is_archived and balance > 0), 'No route summary count matches bill_balances');
  perform t.ok(sm.outstanding::numeric = (select coalesce(sum(balance),0) from bill_balances where route_id is null and not is_archived and balance > 0), 'No route summary outstanding matches bill_balances');
  perform t.ok(exists(select 1 from audit_logs where entity_type='route' and entity_id=r and action='created'), 'route creation audit logged');
  perform t.ok(exists(select 1 from audit_logs where entity_type='route' and action='updated' and entity_id=(select id from routes where name='Historical')), 'route updates audit logged');
  perform t.ok(exists(select 1 from audit_logs where entity_type='bill' and action='route_changed' and entity_id=b2 and previous_values->>'route_id' is not null and new_values->>'route_id' is null), 'single bill route changes audit previous and new values');
  select array_agg(attname::text order by attnum) into cols from pg_attribute where attrelid='public.bill_balances'::regclass and attnum > 0 and not attisdropped;
  perform t.ok(cols = array['bill_id','business_id','bill_number','series_prefix','amount','bill_date','due_date','collected','balance','payment_status','paid_date','retention_until','is_archived','assignment_id','salesperson_id','route_id'], 'bill_balances keeps the existing column order and appends route_id last');
  perform t.ok(not exists(select 1 from bill_balances bb join bills b on b.id=bb.bill_id where bb.collected <> coalesce((select sum(case when p.kind='payment' then p.amount else -p.amount end) from payments p where p.bill_id=b.id),0) or bb.balance <> b.amount-bb.collected or bb.is_archived <> (bb.balance <= 0)), 'bill_balances existing financial and archive values remain unchanged');
end $$;

-- Salespeople can read their business routes, but route RPCs remain owner-only and their bill RPC stays assignment-scoped.
reset role;
select set_config('t.exp_sp_bills', coalesce((select string_agg(i.bill_id::text, ',') from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id where a.salesperson_id = 'a3000000-0000-0000-0000-000000000001' and i.released_at is null), ''), false);
select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ declare r uuid; begin
  select id into r from routes where name = 'North Loop';
  perform t.ok(r is not null, 'salesperson can read own business route');
  perform t.err($q$select create_route('SP route', 3::smallint)$q$, 'NOT_AUTHORIZED', 'salesperson cannot create routes');
  perform t.err(format('select update_route(%L,%L,3::smallint,true)', r, 'SP edit'), 'NOT_AUTHORIZED', 'salesperson cannot update routes');
  perform t.err(format('select delete_route(%L)', r), 'NOT_AUTHORIZED', 'salesperson cannot delete routes');
  perform t.err(format('select set_bill_route(%L,%L)', '00000000-0000-0000-0000-000000000001', r), 'NOT_AUTHORIZED', 'salesperson cannot assign a bill route');
  perform t.err(format('select assign_bills_to_route(array[%L]::uuid[],%L)', '00000000-0000-0000-0000-000000000001', r), 'NOT_AUTHORIZED', 'salesperson cannot bulk assign routes');
  perform t.ok((select count(*) from sp_my_bills()) = cardinality(string_to_array(nullif(current_setting('t.exp_sp_bills'), ''), ','))
    and not exists (select 1 from sp_my_bills() x where x.bill_id::text <> all (string_to_array(current_setting('t.exp_sp_bills'), ','))), 'salesperson route data contains only their assigned bills');
end $$;

reset role;
set role anon;
select t.claim(null);
select t.err($q$select create_route('Anon',1::smallint)$q$, 'permission denied', 'anon cannot create routes');
select t.err($q$select update_route('a9000000-0000-0000-0000-000000000001','Anon',1::smallint,true)$q$, 'permission denied', 'anon cannot update routes');
select t.err($q$select delete_route('a9000000-0000-0000-0000-000000000001')$q$, 'permission denied', 'anon cannot delete routes');
select t.err($q$select set_bill_route('00000000-0000-0000-0000-000000000001','a9000000-0000-0000-0000-000000000001')$q$, 'permission denied', 'anon cannot assign bill routes');
select t.err($q$select assign_bills_to_route(array['00000000-0000-0000-0000-000000000001']::uuid[],'a9000000-0000-0000-0000-000000000001')$q$, 'permission denied', 'anon cannot bulk assign routes');
reset role;

-- 0008: handover_checks(uuid[]) == calling handover_check(id) one by one, with the same security behaviour.
reset role;

-- ---------------------------------------------------------------- fixture (owner A): two assignments, three handovers, one later reversal
set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare b1 uuid; b2 uuid; b3 uuid; a1 uuid; a2 uuid; h1 uuid; h2 uuid; h3 uuid; p1 uuid; begin
  select bill_id into b1 from create_bill('HC-', 1, 0, 300, null, null, 'hc', (select id from public.routes where business_id = current_business_id() order by id limit 1));
  select bill_id into b2 from create_bill('HC-', 2, 0, 400, null, null, 'hc', (select id from public.routes where business_id = current_business_id() order by id limit 1));
  select bill_id into b3 from create_bill('HC-', 3, 0, 500, null, null, 'hc', (select id from public.routes where business_id = current_business_id() order by id limit 1));
  a1 := assign_bills('a3000000-0000-0000-0000-000000000001', array[b1, b2], 'hc');
  a2 := assign_bills('a3000000-0000-0000-0000-000000000002', array[b3], 'hc');
  perform record_collection(jsonb_build_array(jsonb_build_object('bill_id', b1, 'amount', '100')), null, 'cash', 'hc', a1, null, null, 'hc-key-00001');
  perform record_collection(jsonb_build_array(jsonb_build_object('bill_id', b2, 'amount', '100')), null, 'cash', 'hc', a1, null, null, 'hc-key-00002');
  perform record_collection(jsonb_build_array(jsonb_build_object('bill_id', b3, 'amount', '100')), null, 'cash', 'hc', a2, null, null, 'hc-key-00003');
  h1 := record_handover('assignment', a1, null, null, null, null, 200, 0, 'hc1');
  h2 := record_handover('assignment', a2, null, null, null, null, 100, 0, 'hc2');
  h3 := record_handover('period', null, 'a3000000-0000-0000-0000-000000000001', current_date, current_date, null, 50, 0, 'hc3 draft', 'draft');
  select id into p1 from payments where bill_id = b1 and kind = 'payment';
  perform reverse_payment(p1, 'reversed after the handover was recorded');          -- h1 now has one reversal since it was recorded
  perform t.put('H1', h1::text); perform t.put('H2', h2::text); perform t.put('H3', h3::text);
end $$;

-- ---------------------------------------------------------------- 1. equals the single function, id by id
do $$ declare ids uuid[] := array[t.get('H1')::uuid, t.get('H2')::uuid, t.get('H3')::uuid]; b jsonb; s jsonb; begin
  b := handover_checks(ids);
  select jsonb_object_agg(i::text, handover_check(i)) into s from unnest(ids) i;
  perform t.ok(b = s, 'batch output equals handover_check called one by one (owner A, three handovers)');
  perform t.ok((select array_agg(k order by k) from jsonb_object_keys(b) k) = (select array_agg(i::text order by i::text) from unnest(ids) i), 'the map is keyed by handover id as text, with exactly the requested ids');
  perform t.ok((b->(t.get('H1')))->>'reversed_count' = '1' and (b->(t.get('H2')))->>'reversed_count' = '0', 'non-trivial data: h1 reports its later reversal, h2 reports none');
  perform t.ok(jsonb_typeof(b->(t.get('H1'))) = 'object' and (b->(t.get('H1'))) ? 'cash_expected_adjusted', 'each value has the full shape handover_check returns');
  perform t.ok(handover_checks(array[ids[1], ids[1], ids[2]]) = handover_checks(array[ids[1], ids[2]]), 'duplicate ids are computed once');
  perform t.ok(handover_checks(array[]::uuid[]) = '{}'::jsonb and handover_checks(null) = '{}'::jsonb, 'empty and NULL arrays give an empty map (for an owner)');
  perform t.ok(handover_checks((select array_agg(t.get('H1')::uuid) from generate_series(1, 100))) = handover_checks(array[t.get('H1')::uuid]), 'exactly 100 ids are accepted');
  perform t.err(format('select handover_checks((select array_agg(%L::uuid) from generate_series(1, 101)))', t.get('H1')), 'TOO_MANY_HANDOVERS', 'arrays over 100 ids are rejected');
  perform t.err(format('select handover_checks(array[%L::uuid, %L::uuid])', t.get('H1'), gen_random_uuid()), 'HANDOVER_NOT_FOUND', 'one unknown id fails the call exactly like the single function (all or nothing)');
  perform t.err(format('select handover_check(%L)', gen_random_uuid()), 'HANDOVER_NOT_FOUND', 'sanity: the single function gives the same error for an unknown id');
end $$;
reset role;

-- ---------------------------------------------------------------- 2. another business: same behaviour as the single function
set role authenticated; select t.claim('b1000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.err(format('select handover_check(%L)', t.get('H1')), 'HANDOVER_NOT_FOUND', 'single: owner B cannot see A''s handover');
  perform t.err(format('select handover_checks(array[%L::uuid])', t.get('H1')), 'HANDOVER_NOT_FOUND', 'batch: owner B gets the same error for A''s handover');
  perform t.err(format('select handover_checks(array[%L::uuid, %L::uuid, %L::uuid])', t.get('H1'), t.get('H2'), t.get('H3')), 'HANDOVER_NOT_FOUND', 'batch: nothing from A leaks to B, not even partially');
  perform t.ok(handover_checks(array[]::uuid[]) = '{}'::jsonb, 'owner B with no ids gets an empty map');
end $$;
reset role;

-- ---------------------------------------------------------------- 3. callers who are not active owners
set role authenticated; select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.err(format('select handover_check(%L)', t.get('H1')), 'NOT_AUTHORIZED', 'single: a salesperson is refused');
  perform t.err(format('select handover_checks(array[%L::uuid])', t.get('H1')), 'NOT_AUTHORIZED', 'batch: a salesperson is refused');
  perform t.err('select handover_checks(array[]::uuid[])', 'NOT_AUTHORIZED', 'batch: a salesperson is refused even with an empty array');
end $$;
reset role;
set role authenticated; select t.claim('a1000000-0000-0000-0000-0000000000f1');      -- inactive owner created in 80_reversal_owner_only.sql
do $$ begin perform t.err(format('select handover_checks(array[%L::uuid])', t.get('H1')), 'NOT_AUTHORIZED', 'batch: an inactive owner is refused'); end $$;
reset role;
set role authenticated; select t.claim('99999999-9999-9999-9999-999999999999');
do $$ begin perform t.err(format('select handover_checks(array[%L::uuid])', t.get('H1')), 'NOT_AUTHORIZED', 'batch: a signed-in user with no profile is refused'); end $$;
reset role;
set role anon;
do $$ begin perform t.err(format('select handover_checks(array[%L::uuid])', t.get('H1')), 'permission denied', 'batch: anon cannot execute it'); end $$;
reset role;

-- ---------------------------------------------------------------- 4. grants and attributes mirror handover_check
do $$ declare s pg_proc; b pg_proc; begin
  select * into s from pg_proc where oid = 'public.handover_check(uuid)'::regprocedure;
  select * into b from pg_proc where oid = 'public.handover_checks(uuid[])'::regprocedure;
  perform t.ok(b.prosecdef = s.prosecdef and b.provolatile = s.provolatile and b.prorettype = s.prorettype and b.prolang = s.prolang, 'same security definer / volatility / return type / language as handover_check');
  perform t.ok(b.proconfig = s.proconfig and b.proconfig::text like '%search_path=public, pg_temp%', 'same pinned search_path');
  perform t.ok(not has_function_privilege('anon', b.oid, 'execute') and not has_function_privilege('public', b.oid, 'execute'), 'not executable by PUBLIC / anon');
  perform t.ok(has_function_privilege('authenticated', b.oid, 'execute'), 'executable by authenticated');
  perform t.ok(not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and (has_function_privilege('public', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))),
               '0004 invariant still holds: no public function is executable by PUBLIC or anon');
end $$;

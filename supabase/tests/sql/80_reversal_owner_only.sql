-- Payment reversal is owner-only. reverse_payment() is the ONLY thing that can create a reversal row; this file proves who can and cannot run it.
reset role;

-- An owner whose profile has been deactivated (separate user, same business as owner A).
insert into auth.users(id, email) values ('a1000000-0000-0000-0000-0000000000f1', 'inactive-owner@x.test');
insert into profiles(user_id, business_id, role, active) values ('a1000000-0000-0000-0000-0000000000f1', 'a0000000-0000-0000-0000-000000000001', 'owner', false);

-- ---------------------------------------------------------------- fixture: one verified payment in business A, made by the owner
set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare b uuid; begin
  select bill_id into b from create_bill('RV-', 1, 0, 500, null, null, 'reversal fixture', (select id from public.routes where business_id = current_business_id() order by id limit 1));
  perform record_collection(jsonb_build_array(jsonb_build_object('bill_id', b, 'amount', '200')), null, 'cash', 'rv', null, null, null, 'rv-key-00001');
  perform t.put('RV_BILL', b::text);
end $$;
reset role;
select t.put('RV_PAY', (select id::text from payments where bill_id = t.get('RV_BILL')::uuid and kind = 'payment'));
select t.put('RV_REV_BEFORE', (select count(*)::text from payments where kind = 'reversal'));
select t.put('RV_AUD_BEFORE', (select count(*)::text from audit_logs where action = 'payment_reversed'));

-- ---------------------------------------------------------------- 1. who is allowed to execute it at all
do $$ begin
  perform t.ok(not has_function_privilege('anon',   'public.reverse_payment(uuid,text)', 'execute'), 'anon has no EXECUTE on reverse_payment');
  perform t.ok(not has_function_privilege('public', 'public.reverse_payment(uuid,text)', 'execute'), 'PUBLIC has no EXECUTE on reverse_payment');
  perform t.ok(has_function_privilege('authenticated', 'public.reverse_payment(uuid,text)', 'execute'), 'authenticated can call it (owners are authenticated); the function itself decides');
  perform t.ok((select prosecdef and proconfig::text like '%search_path=public, pg_temp%' from pg_proc where oid = 'public.reverse_payment(uuid,text)'::regprocedure), 'SECURITY DEFINER with a pinned search_path');
  perform t.ok(not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname <> 'reverse_payment' and p.prosrc ~* 'insert\s+into\s+(public\.)?payments[^;]*''reversal'''),
               'no other function inserts a reversal row');
end $$;

-- ---------------------------------------------------------------- 2. the four callers who must be refused
-- 2a. anon
set role anon;
do $$ begin perform t.err(format('select reverse_payment(%L, ''not allowed'')', t.get('RV_PAY')), 'permission denied', 'anon cannot execute reverse_payment'); end $$;
reset role;

-- 2b. a salesperson of the SAME business (the payment is even on a bill assigned to nobody they own)
set role authenticated; select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.err(format('select reverse_payment(%L, ''not allowed'')', t.get('RV_PAY')), 'NOT_AUTHORIZED', 'a salesperson cannot reverse a payment in their own business');
  perform t.err(format('select reverse_payment(%L, ''not allowed'')', gen_random_uuid()), 'NOT_AUTHORIZED', 'a salesperson is refused before the payment is even looked up (no existence oracle)');
end $$;
reset role;

-- 2c. an owner of the same business whose profile is inactive
set role authenticated; select t.claim('a1000000-0000-0000-0000-0000000000f1');
do $$ begin
  perform t.err(format('select reverse_payment(%L, ''not allowed'')', t.get('RV_PAY')), 'NOT_AUTHORIZED', 'an inactive owner cannot reverse a payment');
  perform t.ok(whoami() is not null and (whoami()->>'active')::boolean = false, 'sanity: that user does resolve as an owner profile, just inactive');
end $$;
reset role;

-- 2d. the owner of ANOTHER business
set role authenticated; select t.claim('b1000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.err(format('select reverse_payment(%L, ''not allowed'')', t.get('RV_PAY')), 'PAYMENT_NOT_FOUND', 'another business''s owner cannot reverse it (the payment is invisible to them)');
  perform t.err(format('select reverse_payment(%L, ''not allowed'')', gen_random_uuid()), 'PAYMENT_NOT_FOUND', 'same answer for a payment that does not exist at all: nothing leaks about other tenants');
end $$;
reset role;

-- 2e. an authenticated user with no profile at all
set role authenticated; select t.claim('99999999-9999-9999-9999-999999999999');
do $$ begin perform t.err(format('select reverse_payment(%L, ''not allowed'')', t.get('RV_PAY')), 'NOT_AUTHORIZED', 'a signed-in user without a profile cannot reverse a payment'); end $$;
reset role;

-- ---------------------------------------------------------------- 3. no side door: nobody can write a reversal row directly
set role authenticated; select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.err(format($q$insert into payments(business_id, bill_id, kind, amount, payment_date, method, reverses_payment_id, reason) values ('a0000000-0000-0000-0000-000000000001', %L, 'reversal', 200, current_date, 'cash', %L, 'direct')$q$, t.get('RV_BILL'), t.get('RV_PAY')),
                'permission denied', 'even the owner cannot INSERT a reversal row directly');
end $$;
reset role;
set role anon;
do $$ begin perform t.err(format($q$insert into payments(business_id, bill_id, kind, amount, payment_date, method, reverses_payment_id, reason) values ('a0000000-0000-0000-0000-000000000001', %L, 'reversal', 200, current_date, 'cash', %L, 'direct')$q$, t.get('RV_BILL'), t.get('RV_PAY')),
                'permission denied', 'anon cannot INSERT into payments'); end $$;
reset role;

-- ---------------------------------------------------------------- 4. every refused attempt left no trace
do $$ begin
  perform t.ok((select count(*) from payments where kind = 'reversal')::text = t.get('RV_REV_BEFORE'), 'no reversal rows were created by any refused attempt');
  perform t.ok((select count(*) from audit_logs where action = 'payment_reversed')::text = t.get('RV_AUD_BEFORE'), 'no payment_reversed audit entries were written by any refused attempt');
  perform t.ok(not exists (select 1 from payments where reverses_payment_id = t.get('RV_PAY')::uuid), 'the payment is still un-reversed');
  perform t.ok((select balance from bill_balances where bill_id = t.get('RV_BILL')::uuid) = 300, 'the bill balance is untouched (500 - 200)');
end $$;

-- ---------------------------------------------------------------- 5. positive control: the active owner of that business can
set role authenticated; select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare r uuid; begin
  r := reverse_payment(t.get('RV_PAY')::uuid, 'owner reverses it');
  perform t.ok(r is not null, 'the active owner of the business CAN reverse the payment (so the refusals above are real)');
end $$;
reset role;
do $$ begin
  perform t.ok((select count(*) from payments where reverses_payment_id = t.get('RV_PAY')::uuid) = 1, 'exactly one reversal row was created');
  perform t.ok((select balance from bill_balances where bill_id = t.get('RV_BILL')::uuid) = 500, 'balance is restored to 500');
  perform t.ok((select created_by from payments where reverses_payment_id = t.get('RV_PAY')::uuid) = 'a1000000-0000-0000-0000-000000000001', 'the reversal is attributed to the owner who did it');
end $$;

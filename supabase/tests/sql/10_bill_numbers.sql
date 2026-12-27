set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$
declare r record;
begin
  -- The exact failing case from the audit: width 0 used to save "INV " and hang suggest_next_bill_number.
  select * into r from create_bill('INV ', 2002, 0, 100, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1));
  perform t.ok(r.bill_number = 'INV 2002' and r.next_suggestion = 'INV 2003', 'INV 2002 width 0 saves "INV 2002" and suggests INV 2003');
  select * into r from create_bill('INV ', 1, 4, 100, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1));
  perform t.ok(r.bill_number = 'INV 0001' and r.next_suggestion = 'INV 0002', 'INV 0001 keeps 4-digit padding');
  select * into r from create_bill('', 500, 0, 100, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1));
  perform t.ok(r.bill_number = '500' and r.next_suggestion = '501', 'empty prefix (numbers only) works');
  select * into r from create_bill('W-', 7, 3, 100, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1));
  perform t.ok(r.bill_number = 'W-007' and r.next_suggestion = 'W-008', 'width 3 formatting');
  select * into r from create_bill('R-', 999, 3, 100, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1));
  perform t.ok(r.bill_number = 'R-999' and r.next_suggestion = 'R-1000', 'rollover past padding width does not truncate (999 -> 1000)');
  select * into r from create_bill('R-', 1000, 3, 100, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1));
  perform t.ok(r.bill_number = 'R-1000' and r.next_suggestion = 'R-1001', 'R-1000 saved intact');
  perform t.err($q$select * from create_bill('INV ', 2002, 0, 100, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1))$q$, 'DUPLICATE_BILL', 'duplicate bill number rejected');
  -- series with a gap: skip numbers that already exist
  perform create_bill('S-', 1, 0, 10, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1));
  perform create_bill('S-', 3, 0, 10, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1));
  select * into r from create_bill('S-', 2, 0, 10, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1));
  perform t.ok(r.next_suggestion = 'S-4', 'suggestion skips existing S-3 and returns S-4');
  perform t.ok(suggest_next_bill_number('NOPE-') is null, 'unknown series -> null (no loop)');
  -- invalid input fails safely
  perform t.err($q$select * from create_bill('X', 1, 20, 10, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1))$q$, 'INVALID_NUMBER', 'padding > 12 rejected');
  perform t.err($q$select * from create_bill('X', -1, 0, 10, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1))$q$, 'INVALID_NUMBER', 'negative number rejected');
  perform t.err($q$select * from create_bill('X', null, 0, 10, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1))$q$, 'INVALID_NUMBER', 'null number rejected');
  perform t.err($q$select * from create_bill('123456789012345678901', 1, 0, 10, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1))$q$, 'INVALID_NUMBER', 'prefix over 20 chars rejected');
  perform t.err($q$select * from create_bill('X', 1, 0, 10.005, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1))$q$, 'INVALID_AMOUNT', 'amount with 3 decimals rejected, not rounded');
  perform t.err($q$select * from create_bill('X', 1, 0, 0, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1))$q$, 'INVALID_AMOUNT', 'zero amount rejected');
end $$;
-- Sequential numbering through a series is monotonic
do $$ declare r record; n text; begin
  select * into r from create_bill('Q-', 10, 0, 5, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1));
  for i in 1..5 loop
    n := suggest_next_bill_number('Q-');
    select * into r from create_bill('Q-', substring(n from 3)::bigint, 0, 5, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1));
  end loop;
  perform t.ok(r.bill_number = 'Q-15' and r.next_suggestion = 'Q-16', 'five sequential saves produce Q-11..Q-15');
end $$;
reset role;

-- 0006_perf: owner_bill_totals() semantics + security posture, and the new indexes.

-- ---------------------------------------------------------------- baseline, then known changes as owner A
set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin perform t.put('before', owner_bill_totals()::text); end $$;

do $$
declare b1 uuid; b2 uuid; b3 uuid; b4 uuid;
begin
  select bill_id into b1 from create_bill('PF-', 1, 0, 1000, null, null, 'perf', (select id from public.routes where business_id = current_business_id() order by id limit 1));   -- assigned, unpaid
  select bill_id into b2 from create_bill('PF-', 2, 0,  500, null, null, 'perf', (select id from public.routes where business_id = current_business_id() order by id limit 1));   -- assigned, partly paid (200)
  select bill_id into b3 from create_bill('PF-', 3, 0,  300, null, null, 'perf', (select id from public.routes where business_id = current_business_id() order by id limit 1));   -- unassigned, unpaid
  select bill_id into b4 from create_bill('PF-', 4, 0,  200, null, null, 'perf', (select id from public.routes where business_id = current_business_id() order by id limit 1));   -- unassigned, fully paid -> archived
  perform assign_bills('a3000000-0000-0000-0000-000000000001', array[b1, b2], 'perf');
  perform record_collection(jsonb_build_array(jsonb_build_object('bill_id', b2, 'amount', '200')), null, 'cash', 'perf', null, null, null, 'perf-key-0001');
  perform record_collection(jsonb_build_array(jsonb_build_object('bill_id', b4, 'amount', '200')), null, 'cash', 'perf', null, null, null, 'perf-key-0002');
end $$;

do $$
declare a jsonb := t.get('before')::jsonb; b jsonb := owner_bill_totals();
begin
  perform t.ok(jsonb_typeof(b->'total_amount') = 'string' and jsonb_typeof(b->'total_collected') = 'string' and jsonb_typeof(b->'total_balance') = 'string',
               'sums are returned as text so the app parses money exactly (no float round trip)');
  perform t.ok(jsonb_typeof(b->'active_assigned') = 'number' and jsonb_typeof(b->'active_unassigned') = 'number', 'counts are numbers');
  perform t.ok((b->>'total_amount')::numeric    - (a->>'total_amount')::numeric    = 2000, 'amount sum covers ALL bills incl. the archived one (+1000+500+300+200)');
  perform t.ok((b->>'total_collected')::numeric - (a->>'total_collected')::numeric = 400,  'collected sum includes the partial and the fully paid bill (+200+200)');
  perform t.ok((b->>'total_balance')::numeric   - (a->>'total_balance')::numeric   = 1600, 'balance sum is amount minus collected (+800+300+500... = 1600)');
  perform t.ok((b->>'active_assigned')::int   - (a->>'active_assigned')::int   = 2, 'assigned count: the two assigned, non-archived bills');
  perform t.ok((b->>'active_unassigned')::int - (a->>'active_unassigned')::int = 1, 'unassigned count excludes the archived (fully paid) bill');
end $$;

-- ---------------------------------------------------------------- equals the old client-side arithmetic, for every kind of caller
reset role;
create function t.totals_match_view() returns boolean language plpgsql as $$
declare r jsonb := owner_bill_totals(); ea numeric; ec numeric; eb numeric; eas bigint; eun bigint;
begin
  select coalesce(sum(amount),0), coalesce(sum(collected),0), coalesce(sum(balance),0),
         count(*) filter (where not is_archived and assignment_id is not null), count(*) filter (where not is_archived and assignment_id is null)
    into ea, ec, eb, eas, eun from bill_balances;
  return (r->>'total_amount')::numeric = ea and (r->>'total_collected')::numeric = ec and (r->>'total_balance')::numeric = eb
     and (r->>'active_assigned')::bigint = eas and (r->>'active_unassigned')::bigint = eun;
end $$;
grant execute on function t.totals_match_view() to authenticated;
set role authenticated;

select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin perform t.ok(t.totals_match_view(), 'owner A: totals equal the sums over bill_balances'); perform t.put('ownerA_total', owner_bill_totals()->>'total_amount'); end $$;
select t.claim('b1000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.ok(t.totals_match_view(), 'owner B: totals equal the sums over bill_balances');
  perform t.ok((select count(*) from bill_balances where bill_number like 'PF-%') = 0, 'owner B cannot see A''s bills (RLS)');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.ok(t.totals_match_view(), 'salesperson: RLS still narrows the totals to what the caller may see (no widening)');
  perform t.ok((owner_bill_totals()->>'total_amount')::numeric < t.get('ownerA_total')::numeric, 'salesperson total is strictly smaller than the owner''s: unassigned bills stay hidden from them');
end $$;
select t.claim('99999999-9999-9999-9999-999999999999');   -- authenticated, but no profile: sees nothing
do $$ declare r jsonb := owner_bill_totals(); begin
  perform t.ok(r->>'total_amount' = '0' and r->>'total_collected' = '0' and r->>'total_balance' = '0', 'no visible bills: sums are "0" (still parseable text, not null)');
  perform t.ok((r->>'active_assigned')::int = 0 and (r->>'active_unassigned')::int = 0, 'no visible bills: counts are 0');
end $$;
reset role;

-- ---------------------------------------------------------------- security posture of the function
set role anon;
do $$ begin perform t.err('select owner_bill_totals()', 'permission denied', 'anon cannot execute owner_bill_totals'); end $$;
reset role;
do $$ begin
  perform t.ok((select not prosecdef from pg_proc where oid = 'public.owner_bill_totals()'::regprocedure), 'owner_bill_totals is SECURITY INVOKER (caller RLS applies)');
  perform t.ok((select provolatile = 's' from pg_proc where oid = 'public.owner_bill_totals()'::regprocedure), 'owner_bill_totals is STABLE');
  perform t.ok((select proconfig::text like '%search_path%' from pg_proc where oid = 'public.owner_bill_totals()'::regprocedure), 'search_path is pinned');
  perform t.ok(not has_function_privilege('public', 'public.owner_bill_totals()', 'execute') and not has_function_privilege('anon', 'public.owner_bill_totals()', 'execute'), 'not executable by PUBLIC / anon');
  perform t.ok(has_function_privilege('authenticated', 'public.owner_bill_totals()', 'execute'), 'executable by authenticated');
end $$;

-- ---------------------------------------------------------------- indexes
do $$ begin
  perform t.ok(exists (select 1 from pg_indexes where indexname = 'audit_logs_biz_created_idx'), 'audit_logs (business_id, created_at desc) index exists');
  perform t.ok(exists (select 1 from pg_indexes where indexname = 'audit_logs_entity_idx'), 'audit_logs (entity_id) index exists');
  perform t.ok(exists (select 1 from pg_indexes where indexname = 'bills_bill_number_trgm_idx' and indexdef ilike '%gin%'), 'trigram GIN index on bills.bill_number exists');
end $$;
-- The planner picks the trigram index for the Bills search predicate (seqscan disabled so a tiny test table cannot hide it).
create function t.plan_uses(q text, idx text) returns boolean language plpgsql as $$
declare l text; found boolean := false;
begin
  set local enable_seqscan = off;
  for l in execute 'explain ' || q loop if l like '%' || idx || '%' then found := true; end if; end loop;
  return found;
end $$;
do $$ begin
  perform t.ok(t.plan_uses($q$select id from bills where bill_number ilike '%PF-2%'$q$, 'bills_bill_number_trgm_idx'), 'ilike search on bill_number uses the trigram index');
  perform t.ok(t.plan_uses($q$select id from audit_logs where entity_id = '00000000-0000-0000-0000-000000000001'$q$, 'audit_logs_entity_idx'), 'entity_id lookups use the new index');
  perform t.ok(t.plan_uses($q$select id from audit_logs where business_id = 'a0000000-0000-0000-0000-000000000001' order by created_at desc limit 10$q$, 'audit_logs_biz_created_idx'), 'recent-activity query uses the (business_id, created_at) index');
end $$;

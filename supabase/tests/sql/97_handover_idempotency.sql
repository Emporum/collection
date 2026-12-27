-- 0014: one key, one handover.
create function t.counts() returns text language sql stable security definer set search_path = public, pg_temp as
$$ select (select count(*) from cash_handovers)::text || ':' || (select count(*) from audit_logs where entity_type = 'handover') $$;
grant execute on function t.counts() to authenticated;
set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
create function pg_temp.rec(k uuid, cash numeric default 100, sp uuid default 'a3000000-0000-0000-0000-000000000001', status text default 'submitted') returns jsonb language sql as
$$ select record_handover_once(k, 'period', null, sp, current_date - 1, current_date, current_date, cash, 0, 'idem', status) $$;
do $$
declare a jsonb; b jsonb; before text; after text; k uuid := gen_random_uuid(); c jsonb;
begin
  before := t.counts(); a := pg_temp.rec(k); after := t.counts();
  perform t.ok(a->>'result' = 'created' and split_part(after, ':', 1)::int = split_part(before, ':', 1)::int + 1
    and split_part(after, ':', 2)::int = split_part(before, ':', 2)::int + 1, 'first submission: one handover, one audit row');
  b := pg_temp.rec(k, 100.00);
  perform t.ok(b->>'result' = 'duplicate' and b->>'id' = a->>'id' and t.counts() = after, 'retry returns the original; no new rows or audit');
  perform t.err(format('select pg_temp.rec(%L, 101)', k), 'HANDOVER_KEY_CONFLICT', 'same key, different amount');
  perform t.err(format('select pg_temp.rec(%L, 100, %L, %L)', k, 'a3000000-0000-0000-0000-000000000001', 'draft'), 'HANDOVER_KEY_CONFLICT', 'same key, different status');
  perform t.ok(pg_temp.rec(gen_random_uuid())->>'id' <> a->>'id', 'a new key creates a separate handover');
  c := pg_temp.rec(gen_random_uuid(), 0, 'a3000000-0000-0000-0000-000000000001', 'draft');
  perform submit_handover((c->>'id')::uuid);
  perform t.err($q$select pg_temp.rec(null)$q$, 'IDEMPOTENCY_KEY_REQUIRED', 'key required');
  perform t.put('idem', k::text); perform t.put('idem_id', a->>'id');
end $$;
select t.claim('b1000000-0000-0000-0000-000000000001');
select t.err(format('select pg_temp.rec(%L)', t.get('idem')), 'SALESPERSON_NOT_FOUND', 'another business cannot replay the key against A');
do $$
declare s uuid; r jsonb;
begin
  select id into s from salespersons limit 1;
  r := pg_temp.rec(t.get('idem')::uuid, 100, s);
  perform t.ok(r->>'result' = 'created' and r->>'id' <> t.get('idem_id'), 'business B can use the same key independently');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000001');
select t.err(format('select pg_temp.rec(%L)', t.get('idem')), 'NOT_AUTHORIZED', 'salesperson cannot record or replay');
reset role; set role anon;
select t.err(format('select record_handover_once(%L,%L,null,null,null,null,null,0,0,null)', gen_random_uuid(), 'period'), 'permission denied', 'anon refused');
reset role;

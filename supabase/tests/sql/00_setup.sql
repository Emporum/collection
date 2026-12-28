-- Test helpers + fixtures (business A: owner + 3 salespeople; business B: owner + 1 salesperson).
create schema t;
grant usage on schema t to authenticated, anon, service_role;
create table t.ctx(k text primary key, v text);
grant all on t.ctx to authenticated, anon, service_role;
create function t.put(k text, v text) returns void language sql as $$ insert into t.ctx values (k, v) on conflict (k) do update set v = excluded.v $$;
create function t.get(k text) returns text language sql stable as $$ select v from t.ctx where t.ctx.k = get.k $$;
create function t.claim(u uuid) returns void language sql as $$ select set_config('request.jwt.claims', case when u is null then '' else json_build_object('sub', u)::text end, false) $$;
create function t.ok(c boolean, msg text) returns void language plpgsql as $$
begin if c is not true then raise exception 'FAIL: %', msg; end if; raise notice 'PASS: %', msg; end $$;
-- Runs statement as current role; asserts it fails with a message containing `code`.
create function t.err(stmt text, code text, msg text) returns void language plpgsql as $$
begin
  begin execute stmt; exception when others then
    if sqlerrm like '%' || code || '%' then raise notice 'PASS: % [%]', msg, code; return; end if;
    raise exception 'FAIL: % — expected %, got: %', msg, code, sqlerrm;
  end;
  raise exception 'FAIL: % — statement succeeded but should have failed with %', msg, code;
end $$;
-- Superuser-owned lookups for the secret invitation columns, which the API roles can no longer read (migration 0005, A-03).
create function t.inv(h text) returns uuid language sql stable security definer set search_path = public, pg_temp as $$ select id from public.salesperson_invitations where token_hash = h $$;
create function t.stored_hash(i uuid) returns text language sql stable security definer set search_path = public, pg_temp as $$ select token_hash from public.salesperson_invitations where id = i $$;
create function t.inv_nonce(h text) returns uuid language sql stable security definer set search_path = public, pg_temp as $$ select claim_nonce from public.salesperson_invitations where token_hash = h $$;
-- Records a handover the way a client must since 0015: through record_handover_once with a fresh key. Not SECURITY DEFINER.
create function t.handover(p_mode text, p_assignment uuid, p_salesperson uuid, p_from date, p_to date, p_date date,
  p_cash numeric, p_digital numeric, p_notes text, p_status text default 'submitted') returns uuid language plpgsql as $$   -- plpgsql: the upgrade test loads this before 0014 exists
begin
  return (
(public.record_handover_once(gen_random_uuid(), p_mode, p_assignment, p_salesperson, p_from, p_to, p_date, p_cash, p_digital, p_notes, p_status)->>'id')::uuid;
end $$;
grant execute on all functions in schema t to authenticated, anon, service_role;

insert into auth.users(id, email) values
 ('a1000000-0000-0000-0000-000000000001','ownera@a.test'),
 ('a2000000-0000-0000-0000-000000000001','s1@a.test'),
 ('a2000000-0000-0000-0000-000000000002','s2@a.test'),
 ('a2000000-0000-0000-0000-000000000003','s3@a.test'),
 ('b1000000-0000-0000-0000-000000000001','ownerb@b.test'),
 ('b2000000-0000-0000-0000-000000000001','sb1@b.test');
insert into business_profiles(id, name) values ('a0000000-0000-0000-0000-000000000001','Biz A'),('b0000000-0000-0000-0000-000000000001','Biz B');
insert into salespersons(id, business_id, name) values
 ('a3000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-000000000001','Sam One'),
 ('a3000000-0000-0000-0000-000000000002','a0000000-0000-0000-0000-000000000001','Sue Two'),
 ('a3000000-0000-0000-0000-000000000003','a0000000-0000-0000-0000-000000000001','Stan Three'),
 ('b3000000-0000-0000-0000-000000000001','b0000000-0000-0000-0000-000000000001','Bea One');
insert into profiles(user_id, business_id, role) values
 ('a1000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-000000000001','owner'),
 ('b1000000-0000-0000-0000-000000000001','b0000000-0000-0000-0000-000000000001','owner');
insert into profiles(user_id, business_id, role, salesperson_id) values
 ('a2000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-000000000001','salesperson','a3000000-0000-0000-0000-000000000001'),
 ('a2000000-0000-0000-0000-000000000002','a0000000-0000-0000-0000-000000000001','salesperson','a3000000-0000-0000-0000-000000000002'),
 ('a2000000-0000-0000-0000-000000000003','a0000000-0000-0000-0000-000000000001','salesperson','a3000000-0000-0000-0000-000000000003'),
 ('b2000000-0000-0000-0000-000000000001','b0000000-0000-0000-0000-000000000001','salesperson','b3000000-0000-0000-0000-000000000001');

-- Default active routes used by tests after create_bill gains its required route argument.
insert into public.routes(id, business_id, name, visit_weekday) values
 ('a9000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-000000000001','Test route A',1),
 ('b9000000-0000-0000-0000-000000000001','b0000000-0000-0000-0000-000000000001','Test route B',2);

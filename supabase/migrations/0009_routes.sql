-- 0009: weekly routes. Existing bills deliberately retain a nullable route_id.
begin;

create table public.routes (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.business_profiles(id),
  name text not null check (length(trim(name)) > 0 and name = trim(name) and length(name) <= 80),
  visit_weekday smallint not null check (visit_weekday between 1 and 7),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, business_id)
);
create unique index routes_name_ci_uk on public.routes (business_id, lower(trim(name)));
create index routes_biz_weekday_idx on public.routes (business_id, visit_weekday, is_active);
alter table public.routes enable row level security;
create policy routes_read_own_business on public.routes for select to authenticated
  using (business_id = coalesce(current_business_id(), current_sp_business_id()));
revoke all on public.routes from public, anon, authenticated, service_role;
grant select on public.routes to authenticated;

alter table public.bills add column route_id uuid;
alter table public.bills add constraint bills_route_biz_fk foreign key (route_id, business_id) references public.routes(id, business_id);
create index bills_biz_route_idx on public.bills (business_id, route_id);

-- Append route_id to preserve every existing view column's ordinal position.
create or replace view public.bill_balances with (security_invoker = true) as
select b.id as bill_id, b.business_id, b.bill_number, b.series_prefix, b.amount, b.bill_date, b.due_date,
  coalesce(p.net, 0)::numeric(14,2) as collected,
  (b.amount - coalesce(p.net, 0))::numeric(14,2) as balance,
  case when coalesce(p.net, 0) = 0 then 'unpaid' when (b.amount - p.net) <= 0 then 'paid' else 'partial' end as payment_status,
  case when (b.amount - coalesce(p.net, 0)) <= 0 then p.last_paid else null end as paid_date,
  case when (b.amount - coalesce(p.net, 0)) <= 0 then (p.last_paid + make_interval(months => bp.archive_retention_months))::date else null end as retention_until,
  (b.amount - coalesce(p.net, 0)) <= 0 as is_archived,
  a.assignment_id, a.salesperson_id, b.route_id
from public.bills b
join public.business_profiles bp on bp.id = b.business_id
left join lateral (
  select sum(case when x.kind = 'payment' then x.amount else -x.amount end) as net,
         max(x.payment_date) filter (where x.kind = 'payment' and not exists (select 1 from public.payments r where r.reverses_payment_id = x.id)) as last_paid
  from public.payments x where x.bill_id = b.id) p on true
left join lateral (
  select i.assignment_id, ca.salesperson_id
  from public.collection_assignment_items i join public.collection_assignments ca on ca.id = i.assignment_id
  where i.bill_id = b.id and i.released_at is null limit 1) a on true;

create or replace function public.create_route(p_name text, p_weekday smallint) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_id uuid; v_name text := trim(coalesce(p_name, ''));
begin
  if v_name = '' or length(v_name) > 80 then raise exception 'INVALID_ROUTE_NAME'; end if;
  if p_weekday is null or p_weekday not between 1 and 7 then raise exception 'INVALID_WEEKDAY'; end if;
  insert into routes(business_id, name, visit_weekday) values (v_biz, v_name, p_weekday) returning id into v_id;
  perform audit_event('route', v_id, 'created', null, jsonb_build_object('name', v_name, 'visit_weekday', p_weekday, 'is_active', true));
  return v_id;
exception when unique_violation then raise exception 'DUPLICATE_ROUTE_NAME';
end $$;

create or replace function public.update_route(p_id uuid, p_name text, p_weekday smallint, p_is_active boolean) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); r routes%rowtype; v_name text := trim(coalesce(p_name, ''));
begin
  if v_name = '' or length(v_name) > 80 then raise exception 'INVALID_ROUTE_NAME'; end if;
  if p_weekday is null or p_weekday not between 1 and 7 then raise exception 'INVALID_WEEKDAY'; end if;
  select * into r from routes where id = p_id and business_id = v_biz for update;
  if not found then raise exception 'ROUTE_NOT_FOUND'; end if;
  update routes set name = v_name, visit_weekday = p_weekday, is_active = coalesce(p_is_active, false), updated_at = now() where id = p_id;
  perform audit_event('route', p_id, 'updated', jsonb_build_object('name', r.name, 'visit_weekday', r.visit_weekday, 'is_active', r.is_active),
    jsonb_build_object('name', v_name, 'visit_weekday', p_weekday, 'is_active', coalesce(p_is_active, false)));
exception when unique_violation then raise exception 'DUPLICATE_ROUTE_NAME';
end $$;

create or replace function public.delete_route(p_id uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); r routes%rowtype;
begin
  select * into r from routes where id = p_id and business_id = v_biz for update;
  if not found then raise exception 'ROUTE_NOT_FOUND'; end if;
  if exists (select 1 from bills where business_id = v_biz and route_id = p_id) then raise exception 'ROUTE_HAS_BILLS: deactivate this route instead'; end if;
  delete from routes where id = p_id;
  perform audit_event('route', p_id, 'deleted', jsonb_build_object('name', r.name, 'visit_weekday', r.visit_weekday, 'is_active', r.is_active), null);
end $$;

create or replace function public.set_bill_route(p_bill_id uuid, p_route_id uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_old uuid; v_no text;
begin
  select route_id, bill_number into v_old, v_no from bills where id = p_bill_id and business_id = v_biz for update;
  if not found then raise exception 'BILL_NOT_FOUND'; end if;
  if p_route_id is not null then
    perform 1 from routes where id = p_route_id and business_id = v_biz and is_active for share;
    if not found then raise exception 'INVALID_ROUTE'; end if;
  end if;
  update bills set route_id = p_route_id, updated_at = now() where id = p_bill_id;
  perform audit_event('bill', p_bill_id, 'route_changed', jsonb_build_object('route_id', v_old), jsonb_build_object('route_id', p_route_id, 'bill_number', v_no));
end $$;

create or replace function public.assign_bills_to_route(p_bill_ids uuid[], p_route_id uuid) returns integer
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_count integer; v_ids uuid[]; rec record;
begin
  if p_route_id is null then raise exception 'INVALID_ROUTE'; end if;
  perform 1 from routes where id = p_route_id and business_id = v_biz and is_active for share;
  if not found then raise exception 'INVALID_ROUTE'; end if;
  if p_bill_ids is null or cardinality(p_bill_ids) = 0 then raise exception 'NO_BILLS'; end if;
  if cardinality(p_bill_ids) > 500 then raise exception 'ROUTE_ASSIGNMENT_LIMIT_500'; end if;
  if cardinality(p_bill_ids) <> (select count(distinct x) from unnest(p_bill_ids) x) then raise exception 'DUPLICATE_BILL_IDS'; end if;
  select array_agg(x.id order by x.id) into v_ids from (select id from bills where business_id = v_biz and id = any(p_bill_ids) order by id for update) x;
  if coalesce(cardinality(v_ids), 0) <> cardinality(p_bill_ids) then raise exception 'BILL_NOT_FOUND_OR_NOT_OWNED'; end if;
  v_count := cardinality(v_ids);
  for rec in select id, route_id from bills where business_id = v_biz and id = any(p_bill_ids) order by id loop
    update bills set route_id = p_route_id, updated_at = now() where id = rec.id and business_id = v_biz;
    perform audit_event('bill', rec.id, 'route_changed', jsonb_build_object('route_id', rec.route_id), jsonb_build_object('route_id', p_route_id));
  end loop;
  return v_count;
end $$;

-- create_bill gains a required route parameter. The old signature is removed, not left callable.
drop function public.create_bill(text,bigint,int,numeric,date,date,text);
create function public.create_bill(p_prefix text, p_number bigint, p_pad int, p_amount numeric,
  p_bill_date date, p_due date, p_notes text, p_route_id uuid)
returns table (bill_id uuid, bill_number text, next_suggestion text)
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_pre text := coalesce(p_prefix, ''); v_num text; v_id uuid;
begin
  perform _money(p_amount);
  if p_number is null or p_number < 0 or p_number >= 1000000000000000 or p_pad is null or p_pad < 0 or p_pad > 12 or length(v_pre) > 20 then raise exception 'INVALID_NUMBER'; end if;
  if p_due is not null and p_due < coalesce(p_bill_date, today_ist()) then raise exception 'INVALID_DUE_DATE'; end if;
  if p_route_id is null then raise exception 'INVALID_ROUTE'; end if;
  perform 1 from routes where id = p_route_id and business_id = v_biz and is_active for share;
  if not found then raise exception 'INVALID_ROUTE'; end if;
  perform pg_advisory_xact_lock(hashtextextended(v_biz::text || '|' || v_pre, 0));
  v_num := bill_fmt(v_pre, p_number, p_pad);
  begin
    insert into bills(business_id, bill_number, series_prefix, amount, bill_date, due_date, notes, created_by, route_id)
    values (v_biz, v_num, v_pre, p_amount, coalesce(p_bill_date, today_ist()), p_due, p_notes, auth.uid(), p_route_id) returning id into v_id;
  exception when unique_violation then raise exception 'DUPLICATE_BILL: %', v_num;
  end;
  insert into bill_series(business_id, prefix, pad_width, next_number) values (v_biz, v_pre, p_pad, p_number + 1)
  on conflict (business_id, prefix) do update set next_number = excluded.next_number, pad_width = excluded.pad_width, updated_at = now();
  perform audit_event('bill', v_id, 'created', null, jsonb_build_object('bill_number', v_num, 'amount', p_amount, 'route_id', p_route_id));
  return query select v_id, v_num, suggest_next_bill_number(v_pre);
end $$;

-- Return route metadata on the salesperson's already-authorized assigned bills only.
drop function public.sp_my_bills();
create function public.sp_my_bills() returns table (bill_id uuid, bill_number text, amount numeric, verified_collected numeric, balance numeric,
  pending_mine numeric, pending_total numeric, available numeric, assignment_reference text, assignment_status text, return_pending boolean, payment_status text,
  bill_date date, route_id uuid, route_name text, route_weekday smallint)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_sp uuid := _need_sp();
begin
  return query
  select b.id, b.bill_number, bb.amount, bb.collected, bb.balance,
    coalesce((select sum(s.amount) from collection_submissions s where s.bill_id = b.id and s.status = 'pending' and s.salesperson_id = v_sp), 0)::numeric(14,2),
    _reserved(b.id)::numeric(14,2), greatest(bb.balance - _reserved(b.id), 0)::numeric(14,2),
    a.reference, i.status, i.status = 'pending_return', bb.payment_status, b.bill_date, b.route_id, r.name, r.visit_weekday
  from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id
  join bills b on b.id = i.bill_id and b.business_id = a.business_id join bill_balances bb on bb.bill_id = b.id
  left join routes r on r.id = b.route_id and r.business_id = b.business_id
  where a.salesperson_id = v_sp and a.business_id = current_sp_business_id() and i.released_at is null order by b.bill_number;
end $$;

create or replace function public.route_summary() returns table(route_id uuid, name text, visit_weekday smallint, is_active boolean, unpaid_bills bigint, outstanding text)
language sql stable security invoker set search_path = public, pg_temp as $$
  select r.id, r.name, r.visit_weekday, r.is_active,
    (count(bb.bill_id) filter (where not bb.is_archived and bb.balance > 0))::bigint,
    coalesce(sum(bb.balance) filter (where not bb.is_archived and bb.balance > 0), 0)::numeric(14,2)::text
  from routes r left join bill_balances bb on bb.route_id = r.id and bb.business_id = r.business_id
  where r.business_id = coalesce(current_business_id(), current_sp_business_id())
    and (r.is_active or exists (select 1 from bill_balances x where x.route_id = r.id and x.business_id = r.business_id and not x.is_archived and x.balance > 0))
  group by r.id, r.name, r.visit_weekday, r.is_active
  union all
  select null::uuid, 'No route', null::smallint, false,
    (count(bb.bill_id) filter (where not bb.is_archived and bb.balance > 0))::bigint,
    coalesce(sum(bb.balance) filter (where not bb.is_archived and bb.balance > 0), 0)::numeric(14,2)::text
  from bill_balances bb where bb.business_id = coalesce(current_business_id(), current_sp_business_id()) and bb.route_id is null
$$;

revoke all on function public.create_route(text,smallint), public.update_route(uuid,text,smallint,boolean), public.delete_route(uuid),
  public.set_bill_route(uuid,uuid), public.assign_bills_to_route(uuid[],uuid), public.route_summary(),
  public.create_bill(text,bigint,int,numeric,date,date,text,uuid), public.sp_my_bills() from public, anon, authenticated, service_role;
grant execute on function public.create_route(text,smallint), public.update_route(uuid,text,smallint,boolean), public.delete_route(uuid),
  public.set_bill_route(uuid,uuid), public.assign_bills_to_route(uuid[],uuid), public.route_summary(),
  public.create_bill(text,bigint,int,numeric,date,date,text,uuid), public.sp_my_bills() to authenticated;

commit;

-- 0012: database-side aggregates for figures the app used to sum from row-capped responses, and missing indexes. Additive.
begin;

create function public.owner_payments_net(p_date date) returns text
language sql stable security invoker set search_path = public, pg_temp as $$
  select coalesce(sum(case when kind = 'payment' then amount else -amount end), 0)::text
    from payments where business_id = current_business_id() and payment_date = p_date
$$;

create function public.owner_open_item_counts() returns table(salesperson_id uuid, open_items bigint)
language sql stable security invoker set search_path = public, pg_temp as $$
  select a.salesperson_id, count(*)
    from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id
   where i.released_at is null and a.business_id = current_business_id()
   group by a.salesperson_id
$$;

revoke all on function public.owner_payments_net(date), public.owner_open_item_counts() from public, anon, authenticated, service_role;
grant execute on function public.owner_payments_net(date), public.owner_open_item_counts() to authenticated;

create index if not exists cai_assignment_idx on public.collection_assignment_items (assignment_id);
create index if not exists cai_bill_idx on public.collection_assignment_items (bill_id);
create index if not exists asg_sp_idx on public.collection_assignments (salesperson_id);
create index if not exists asg_biz_assigned_idx on public.collection_assignments (business_id, assigned_at desc);
create index if not exists payments_biz_date_idx on public.payments (business_id, payment_date);
create index if not exists submissions_biz_status_idx on public.collection_submissions (business_id, status, submitted_at desc);

-- Same invariant 0004 enforces: no public function may be executable by PUBLIC or anon.
do $$ begin
  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')) then
    raise exception 'SECURITY GUARD: a public function is executable by anon';
  end if;
end $$;
commit;

-- 0011: server-side rate limiting, bounded free text, collision-safe assignment references. Additive.
begin;

-- Fixed-window counter used only by the Next.js server (service_role). Keys are hashes; no emails or IPs are stored.
create table public.rate_limits (
  key text primary key check (length(key) between 8 and 128),
  window_start timestamptz not null default now(),
  hits int not null default 0
);
alter table public.rate_limits enable row level security;
revoke all on public.rate_limits from public, anon, authenticated, service_role;

create function public.consume_rate_limit(p_key text, p_max int, p_window_seconds int) returns boolean
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_hits int;
begin
  insert into rate_limits as r (key, window_start, hits) values (p_key, now(), 1)
  on conflict (key) do update set
    hits = case when r.window_start <= now() - make_interval(secs => p_window_seconds) then 1 else r.hits + 1 end,
    window_start = case when r.window_start <= now() - make_interval(secs => p_window_seconds) then now() else r.window_start end
  returning hits into v_hits;
  if random() < 0.01 then delete from rate_limits where window_start < now() - interval '2 days'; end if;
  return v_hits <= p_max;
end $$;
create function public.reset_rate_limit(p_key text) returns void
language sql security definer set search_path = public, pg_temp as $$ delete from rate_limits where key = p_key $$;
revoke all on function public.consume_rate_limit(text,int,int), public.reset_rate_limit(text) from public, anon, authenticated, service_role;
grant execute on function public.consume_rate_limit(text,int,int), public.reset_rate_limit(text) to service_role;

-- Free text reachable through the API is bounded. NOT VALID: existing rows are preserved and not re-checked.
do $$
declare x record;
begin
  for x in select * from (values
    ('bills','notes'), ('payments','notes'), ('payments','reason'), ('payments','reported_by'), ('payments','transaction_ref'),
    ('return_requests','reason'), ('return_requests','decision_note'),
    ('payment_correction_requests','reason'), ('payment_correction_requests','decision_note'),
    ('payment_correction_requests','requested_transaction_ref'), ('payment_correction_requests','requested_notes'),
    ('collection_submissions','rejection_reason'), ('salespersons','name'),
    ('cash_handovers','notes'), ('cash_handovers','discrepancy_reason'), ('cash_handovers','resolution_note'),
    ('reconciliation_items','resolution_note'), ('collection_assignments','notes'),
    ('collection_assignment_items','return_reason'), ('audit_logs','reason')) v(t, c)
  loop
    execute format('alter table public.%I add constraint %I check (length(%I) <= 1000) not valid', x.t, x.t || '_' || x.c || '_len_chk', x.c);
  end loop;
end $$;

-- A 6-hex-digit suffix collided once in ~18k assignments (README, known limitations). Widen to 12; nothing else changes.
do $$
declare f text; d text;
begin
  foreach f in array array['public.assign_bills(uuid,uuid[],text)', 'public.reassign_bill(uuid,uuid,text)'] loop
    d := pg_get_functiondef(f::regprocedure);
    if position('substr(gen_random_uuid()::text, 1, 6)' in d) = 0 then raise exception 'unexpected definition of %', f; end if;
    execute replace(d, 'substr(gen_random_uuid()::text, 1, 6)', 'substr(replace(gen_random_uuid()::text, ''-'', ''''), 1, 12)');
  end loop;
end $$;
commit;

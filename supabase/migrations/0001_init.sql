-- Collection: schema, financial functions, views, RLS.
create extension if not exists pgcrypto;

create table business_profiles (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  archive_retention_months int not null default 24 check (archive_retention_months >= 24),
  created_at timestamptz not null default now()
);

create table profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  business_id uuid not null references business_profiles(id),
  role text not null default 'owner' check (role in ('owner'))
);

create or replace function current_business_id() returns uuid
language sql stable security definer set search_path = public as
$$ select business_id from profiles where user_id = auth.uid() $$;

create table salespersons (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references business_profiles(id),
  name text not null check (length(trim(name)) > 0),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table bills (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references business_profiles(id),
  bill_number text not null check (length(trim(bill_number)) > 0),
  series_prefix text,                      -- e.g. 'INV ' (includes separator); null if entered manually
  amount numeric(14,2) not null check (amount > 0),
  bill_date date not null default current_date,
  due_date date,
  notes text,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (business_id, bill_number)
);
create index bills_biz_date_idx on bills (business_id, bill_date desc);

create table bill_series (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references business_profiles(id),
  prefix text not null,                    -- includes separator, e.g. 'INV ' or 'BILL-' or '2026/'
  pad_width int not null default 0 check (pad_width between 0 and 12),
  next_number bigint not null check (next_number >= 0),
  updated_at timestamptz not null default now(),
  unique (business_id, prefix)
);

create table collection_assignments (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references business_profiles(id),
  reference text not null,
  salesperson_id uuid not null references salespersons(id),
  assigned_at timestamptz not null default now(),
  status text not null default 'open' check (status in ('open','closed')),
  notes text,
  created_by uuid references auth.users(id),
  unique (business_id, reference)
);

create table collection_assignment_items (
  id uuid primary key default gen_random_uuid(),
  assignment_id uuid not null references collection_assignments(id),
  bill_id uuid not null references bills(id),
  assigned_amount numeric(14,2) not null,   -- snapshot of the bill's outstanding balance at assignment
  returned_at timestamptz,
  return_reason text
);
-- A bill can have only one active (not returned) assignment.
create unique index one_active_assignment_per_bill
  on collection_assignment_items (bill_id) where returned_at is null;

-- Ledger: payments and reversals are both rows; nothing is ever updated or deleted.
create table payments (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references business_profiles(id),
  bill_id uuid not null references bills(id),
  kind text not null default 'payment' check (kind in ('payment','reversal')),
  amount numeric(14,2) not null check (amount > 0),
  payment_date date not null default current_date,
  method text not null check (method in ('cash','upi','bank_transfer','cheque','other')),
  reported_by text,
  assignment_id uuid references collection_assignments(id),
  transaction_ref text,
  verification_status text not null default 'unverified' check (verification_status in ('unverified','verified','not_applicable')),
  reverses_payment_id uuid unique references payments(id),   -- at most one reversal per payment
  reason text,
  idempotency_key text,
  notes text,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  check ((kind = 'reversal') = (reverses_payment_id is not null)),
  check (kind <> 'reversal' or reason is not null)
);
create unique index payments_idem_idx on payments (business_id, idempotency_key) where idempotency_key is not null;
create index payments_bill_idx on payments (bill_id);

create table cash_handovers (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references business_profiles(id),
  assignment_id uuid references collection_assignments(id),
  handover_date date not null default current_date,
  expected_amount numeric(14,2) not null check (expected_amount >= 0),
  received_amount numeric(14,2) not null check (received_amount >= 0),
  notes text,
  resolution_status text not null default 'open' check (resolution_status in ('open','resolved')),
  resolution_note text,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

create table audit_logs (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references business_profiles(id),
  user_id uuid,
  entity_type text not null,
  entity_id uuid,
  action text not null,
  previous_values jsonb,
  new_values jsonb,
  reason text,
  created_at timestamptz not null default now()
);

-- ---------- Derived balances (single source of truth: the payments ledger) ----------
create view bill_balances with (security_invoker = true) as
select
  b.id as bill_id, b.business_id, b.bill_number, b.series_prefix, b.amount, b.bill_date, b.due_date,
  coalesce(p.net, 0)::numeric(14,2) as collected,
  (b.amount - coalesce(p.net, 0))::numeric(14,2) as balance,
  case when coalesce(p.net,0) = 0 then 'unpaid'
       when b.amount - p.net <= 0 then 'paid' else 'partial' end as payment_status,
  case when b.amount - coalesce(p.net,0) <= 0 then p.last_paid else null end as paid_date,
  case when b.amount - coalesce(p.net,0) <= 0 then
    (p.last_paid + make_interval(months => bp.archive_retention_months))::date end as retention_until,
  (b.amount - coalesce(p.net,0) <= 0) as is_archived,
  a.assignment_id, a.salesperson_id
from bills b
join business_profiles bp on bp.id = b.business_id
left join lateral (
  select sum(case when kind = 'payment' then amount else -amount end) as net,
         max(payment_date) filter (where kind = 'payment') as last_paid
  from payments where bill_id = b.id
) p on true
left join lateral (
  select i.assignment_id, ca.salesperson_id from collection_assignment_items i
  join collection_assignments ca on ca.id = i.assignment_id
  where i.bill_id = b.id and i.returned_at is null limit 1
) a on true;

-- ---------- Functions (invoker rights: RLS applies; each runs in one transaction) ----------
create or replace function audit(p_entity text, p_id uuid, p_action text, p_new jsonb, p_reason text default null)
returns void language sql as $$
  insert into audit_logs(business_id, user_id, entity_type, entity_id, action, new_values, reason)
  values (current_business_id(), auth.uid(), p_entity, p_id, p_action, p_new, p_reason) $$;

-- Create a bill and advance its series counter in one transaction.
create or replace function create_bill(
  p_prefix text, p_number bigint, p_pad int, p_amount numeric, p_bill_date date, p_due date, p_notes text)
returns table (bill_id uuid, bill_number text, next_suggestion text)
language plpgsql as $$
declare v_biz uuid := current_business_id(); v_num text; v_id uuid; v_next bigint;
begin
  if v_biz is null then raise exception 'NOT_AUTHORIZED'; end if;
  if p_number < 0 then raise exception 'INVALID_NUMBER'; end if;
  v_num := p_prefix || lpad(p_number::text, greatest(p_pad, 0), '0');
  begin
    insert into bills(business_id, bill_number, series_prefix, amount, bill_date, due_date, notes, created_by)
    values (v_biz, v_num, p_prefix, p_amount, coalesce(p_bill_date, current_date), p_due, p_notes, auth.uid())
    returning id into v_id;
  exception when unique_violation then
    raise exception 'DUPLICATE_BILL: %', v_num;
  end;
  -- Counter rule: after a successful save, the series continues from the saved number + 1,
  -- even if that is lower than before. Suggestions skip numbers that already exist.
  v_next := p_number + 1;
  insert into bill_series(business_id, prefix, pad_width, next_number)
  values (v_biz, p_prefix, p_pad, v_next)
  on conflict (business_id, prefix) do update set next_number = excluded.next_number, pad_width = excluded.pad_width, updated_at = now();
  perform audit('bill', v_id, 'created', jsonb_build_object('bill_number', v_num, 'amount', p_amount));
  return query select v_id, v_num, suggest_next_bill_number(p_prefix);
end $$;

-- Next free number in a series (skips existing bills). Does not consume the counter.
create or replace function suggest_next_bill_number(p_prefix text) returns text
language plpgsql stable as $$
declare s bill_series%rowtype; n bigint;
begin
  select * into s from bill_series where business_id = current_business_id() and prefix = p_prefix;
  if not found then return null; end if;
  n := s.next_number;
  while exists (select 1 from bills where business_id = s.business_id
                and bill_number = p_prefix || lpad(n::text, s.pad_width, '0')) loop
    n := n + 1;
  end loop;
  return p_prefix || lpad(n::text, s.pad_width, '0');
end $$;

-- Record several payments atomically. Locks each bill; rejects overpayment; idempotent per key.
-- p_items: [{"bill_id": "...", "amount": "5000.00"}]
create or replace function record_collection(
  p_items jsonb, p_date date, p_method text, p_reported_by text, p_assignment uuid,
  p_txn_ref text, p_notes text, p_idempotency_key text)
returns int language plpgsql as $$
declare v_biz uuid := current_business_id(); it jsonb; v_bill bills%rowtype; v_bal numeric; v_amt numeric;
        v_pid uuid; n int := 0; i int := 0;
begin
  if v_biz is null then raise exception 'NOT_AUTHORIZED'; end if;
  if p_idempotency_key is not null and exists
     (select 1 from payments where business_id = v_biz and idempotency_key like p_idempotency_key || '#%') then
    return 0;  -- already processed: safe retry
  end if;
  for it in select * from jsonb_array_elements(p_items) loop
    v_amt := (it->>'amount')::numeric;
    if v_amt is null or v_amt <= 0 then raise exception 'INVALID_AMOUNT'; end if;
    select * into v_bill from bills where id = (it->>'bill_id')::uuid and business_id = v_biz for update;
    if not found then raise exception 'BILL_NOT_FOUND'; end if;
    select balance into v_bal from bill_balances where bill_id = v_bill.id;
    if v_amt > v_bal then
      raise exception 'OVERPAYMENT: % has balance % but % was entered', v_bill.bill_number, v_bal, v_amt;
    end if;
    i := i + 1;
    insert into payments(business_id, bill_id, amount, payment_date, method, reported_by, assignment_id,
      transaction_ref, verification_status, notes, idempotency_key, created_by)
    values (v_biz, v_bill.id, v_amt, coalesce(p_date, current_date), p_method, p_reported_by, p_assignment,
      p_txn_ref, case when p_method = 'cash' then 'not_applicable' else 'unverified' end, p_notes,
      case when p_idempotency_key is null then null else p_idempotency_key || '#' || i end, auth.uid())
    returning id into v_pid;
    perform audit('payment', v_pid, 'recorded', jsonb_build_object('bill', v_bill.bill_number, 'amount', v_amt, 'method', p_method));
    if (select balance from bill_balances where bill_id = v_bill.id) = 0 then
      perform audit('bill', v_bill.id, 'archived', jsonb_build_object('bill_number', v_bill.bill_number));
    end if;
    n := n + 1;
  end loop;
  return n;
end $$;

-- Reverse a payment (preserves original). Restores bill to the active register if it was archived.
create or replace function reverse_payment(p_payment uuid, p_reason text) returns uuid
language plpgsql as $$
declare v_biz uuid := current_business_id(); p payments%rowtype; v_id uuid; was_paid boolean;
begin
  if v_biz is null then raise exception 'NOT_AUTHORIZED'; end if;
  if p_reason is null or length(trim(p_reason)) = 0 then raise exception 'REASON_REQUIRED'; end if;
  select * into p from payments where id = p_payment and business_id = v_biz and kind = 'payment' for update;
  if not found then raise exception 'PAYMENT_NOT_FOUND'; end if;
  perform 1 from bills where id = p.bill_id for update;
  select is_archived into was_paid from bill_balances where bill_id = p.bill_id;
  begin
    insert into payments(business_id, bill_id, kind, amount, payment_date, method, reverses_payment_id, reason, created_by)
    values (v_biz, p.bill_id, 'reversal', p.amount, current_date, p.method, p.id, p_reason, auth.uid())
    returning id into v_id;
  exception when unique_violation then raise exception 'ALREADY_REVERSED';
  end;
  perform audit('payment', v_id, 'reversed', jsonb_build_object('original', p.id, 'amount', p.amount), p_reason);
  if was_paid then
    perform audit('bill', p.bill_id, 'restored_to_active', jsonb_build_object('reversal', v_id), p_reason);
  end if;
  return v_id;
end $$;

-- Assign bills in one operation; the partial unique index blocks double assignment.
create or replace function assign_bills(p_salesperson uuid, p_bills uuid[], p_notes text) returns uuid
language plpgsql as $$
declare v_biz uuid := current_business_id(); v_id uuid; b uuid; v_bal numeric; v_ref text;
begin
  if v_biz is null then raise exception 'NOT_AUTHORIZED'; end if;
  v_ref := 'A-' || to_char(now(), 'YYMMDD') || '-' || substr(gen_random_uuid()::text, 1, 4);
  insert into collection_assignments(business_id, reference, salesperson_id, notes, created_by)
  values (v_biz, v_ref, p_salesperson, p_notes, auth.uid()) returning id into v_id;
  foreach b in array p_bills loop
    select balance into v_bal from bill_balances where bill_id = b and business_id = v_biz;
    if v_bal is null or v_bal <= 0 then raise exception 'BILL_NOT_ASSIGNABLE'; end if;
    begin
      insert into collection_assignment_items(assignment_id, bill_id, assigned_amount) values (v_id, b, v_bal);
    exception when unique_violation then raise exception 'ALREADY_ASSIGNED';
    end;
  end loop;
  perform audit('assignment', v_id, 'created', jsonb_build_object('reference', v_ref, 'bills', p_bills));
  return v_id;
end $$;

-- ---------- Row Level Security ----------
do $$ declare t text; begin
  foreach t in array array['salespersons','bills','bill_series','collection_assignments','payments','cash_handovers','audit_logs'] loop
    execute format('alter table %I enable row level security', t);
    execute format('create policy %I on %I for select using (business_id = current_business_id())', t||'_sel', t);
  end loop;
end $$;
alter table business_profiles enable row level security;
alter table profiles enable row level security;
alter table collection_assignment_items enable row level security;
create policy bp_sel on business_profiles for select using (id = current_business_id());
create policy pr_sel on profiles for select using (user_id = auth.uid());
create policy cai_sel on collection_assignment_items for select
  using (exists (select 1 from collection_assignments a where a.id = assignment_id and a.business_id = current_business_id()));

-- Writes: ordinary tables allow insert/update by the owner's business; ledger and audit are insert-only.
create policy sp_ins on salespersons for insert with check (business_id = current_business_id());
create policy sp_upd on salespersons for update using (business_id = current_business_id());
create policy bills_ins on bills for insert with check (business_id = current_business_id());
create policy bills_upd on bills for update using (business_id = current_business_id());
create policy series_ins on bill_series for insert with check (business_id = current_business_id());
create policy series_upd on bill_series for update using (business_id = current_business_id());
create policy asg_ins on collection_assignments for insert with check (business_id = current_business_id());
create policy asg_upd on collection_assignments for update using (business_id = current_business_id());
create policy cai_ins on collection_assignment_items for insert
  with check (exists (select 1 from collection_assignments a where a.id = assignment_id and a.business_id = current_business_id()));
create policy cai_upd on collection_assignment_items for update
  using (exists (select 1 from collection_assignments a where a.id = assignment_id and a.business_id = current_business_id()));
create policy pay_ins on payments for insert with check (business_id = current_business_id());
create policy ho_ins on cash_handovers for insert with check (business_id = current_business_id());
create policy ho_upd on cash_handovers for update using (business_id = current_business_id());
create policy audit_ins on audit_logs for insert with check (business_id = current_business_id());
-- No update/delete policies on payments or audit_logs => financial records are immutable.
revoke delete on payments, audit_logs, bills, cash_handovers from authenticated;
revoke update on payments, audit_logs from authenticated;

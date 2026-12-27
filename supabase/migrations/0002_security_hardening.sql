-- 0002: least-privilege hardening, tenant-consistent FKs, definer-only financial writes, handover workflow.
-- Corrective migration on top of 0001. Not yet executed against a real Postgres (see README).

-- 1. Tenant-consistent foreign keys: a row can only reference rows of the same business.
alter table bills add constraint bills_id_biz_uk unique (id, business_id);
alter table salespersons add constraint sp_id_biz_uk unique (id, business_id);
alter table collection_assignments add constraint asg_id_biz_uk unique (id, business_id);
alter table payments add constraint pay_id_biz_uk unique (id, business_id);
alter table payments add constraint pay_bill_biz_fk foreign key (bill_id, business_id) references bills(id, business_id);
alter table payments add constraint pay_asg_biz_fk foreign key (assignment_id, business_id) references collection_assignments(id, business_id);
alter table payments add constraint pay_rev_biz_fk foreign key (reverses_payment_id, business_id) references payments(id, business_id);
alter table collection_assignments add constraint asg_sp_biz_fk foreign key (salesperson_id, business_id) references salespersons(id, business_id);
alter table cash_handovers add constraint ho_asg_biz_fk foreign key (assignment_id, business_id) references collection_assignments(id, business_id);
alter table cash_handovers add column salesperson_id uuid,
  add column digital_reported numeric(14,2) not null default 0 check (digital_reported >= 0),
  add column digital_verified numeric(14,2) not null default 0 check (digital_verified >= 0),
  add constraint ho_sp_biz_fk foreign key (salesperson_id, business_id) references salespersons(id, business_id),
  add constraint ho_digital_chk check (digital_verified <= digital_reported);

-- 2. Remove every direct-write path to financial/structural tables. Writes go through functions only.
drop policy bills_ins on bills;           drop policy bills_upd on bills;
drop policy series_ins on bill_series;    drop policy series_upd on bill_series;
drop policy asg_ins on collection_assignments; drop policy asg_upd on collection_assignments;
drop policy cai_ins on collection_assignment_items; drop policy cai_upd on collection_assignment_items;
drop policy pay_ins on payments;
drop policy ho_ins on cash_handovers;     drop policy ho_upd on cash_handovers;
drop policy audit_ins on audit_logs;
revoke all on all tables in schema public from anon, authenticated;
grant select on business_profiles, profiles, salespersons, bills, bill_series, collection_assignments,
  collection_assignment_items, payments, cash_handovers, audit_logs, bill_balances to authenticated;
-- Salespeople are plain labels: owner may add/rename/deactivate directly (RLS-scoped, no delete).
grant insert (business_id, name, active), update (name, active) on salespersons to authenticated;
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke execute on functions from public;

-- 3. View: paid date ignores payments that were later reversed.
create or replace view bill_balances with (security_invoker = true) as
select b.id as bill_id, b.business_id, b.bill_number, b.series_prefix, b.amount, b.bill_date, b.due_date,
  coalesce(p.net, 0)::numeric(14,2) as collected,
  (b.amount - coalesce(p.net, 0))::numeric(14,2) as balance,
  case when coalesce(p.net,0) = 0 then 'unpaid' when b.amount - p.net <= 0 then 'paid' else 'partial' end as payment_status,
  case when b.amount - coalesce(p.net,0) <= 0 then p.last_paid end as paid_date,
  case when b.amount - coalesce(p.net,0) <= 0 then (p.last_paid + make_interval(months => bp.archive_retention_months))::date end as retention_until,
  (b.amount - coalesce(p.net,0) <= 0) as is_archived, a.assignment_id, a.salesperson_id
from bills b join business_profiles bp on bp.id = b.business_id
left join lateral (
  select sum(case when x.kind = 'payment' then x.amount else -x.amount end) as net,
         max(x.payment_date) filter (where x.kind = 'payment' and not exists
           (select 1 from payments r where r.reverses_payment_id = x.id)) as last_paid
  from payments x where x.bill_id = b.id) p on true
left join lateral (
  select i.assignment_id, ca.salesperson_id from collection_assignment_items i
  join collection_assignments ca on ca.id = i.assignment_id
  where i.bill_id = b.id and i.returned_at is null limit 1) a on true;
grant select on bill_balances to authenticated;

-- 4. Functions: SECURITY DEFINER with pinned search_path, explicit tenant scoping, no PUBLIC execute.
create or replace function today_ist() returns date language sql stable
set search_path = pg_catalog as $$ select (now() at time zone 'Asia/Kolkata')::date $$;

create or replace function audit(p_entity text, p_id uuid, p_action text, p_new jsonb, p_reason text default null)
returns void language sql security definer set search_path = public, pg_temp as $$
  insert into audit_logs(business_id, user_id, entity_type, entity_id, action, new_values, reason)
  values (current_business_id(), auth.uid(), p_entity, p_id, p_action, p_new, p_reason) $$;

create or replace function create_bill(p_prefix text, p_number bigint, p_pad int, p_amount numeric,
  p_bill_date date, p_due date, p_notes text)
returns table (bill_id uuid, bill_number text, next_suggestion text)
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := current_business_id(); v_num text; v_id uuid;
begin
  if v_biz is null then raise exception 'NOT_AUTHORIZED'; end if;
  if p_amount is null or p_amount <= 0 or scale(p_amount) > 2 then raise exception 'INVALID_AMOUNT'; end if;
  if p_number is null or p_number < 0 or p_pad < 0 or p_pad > 12 or length(coalesce(p_prefix,'')) > 20 then raise exception 'INVALID_NUMBER'; end if;
  if p_due is not null and p_due < coalesce(p_bill_date, today_ist()) then raise exception 'INVALID_DUE_DATE'; end if;
  v_num := coalesce(p_prefix,'') || lpad(p_number::text, p_pad, '0');
  begin
    insert into bills(business_id, bill_number, series_prefix, amount, bill_date, due_date, notes, created_by)
    values (v_biz, v_num, coalesce(p_prefix,''), p_amount, coalesce(p_bill_date, today_ist()), p_due, p_notes, auth.uid())
    returning id into v_id;
  exception when unique_violation then raise exception 'DUPLICATE_BILL: %', v_num;
  end;
  insert into bill_series(business_id, prefix, pad_width, next_number)
  values (v_biz, coalesce(p_prefix,''), p_pad, p_number + 1)
  on conflict (business_id, prefix) do update set next_number = excluded.next_number, pad_width = excluded.pad_width, updated_at = now();
  perform audit('bill', v_id, 'created', jsonb_build_object('bill_number', v_num, 'amount', p_amount));
  return query select v_id, v_num, suggest_next_bill_number(coalesce(p_prefix,''));
end $$;

create or replace function suggest_next_bill_number(p_prefix text) returns text
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare s bill_series%rowtype; n bigint;
begin
  select * into s from bill_series where business_id = current_business_id() and prefix = p_prefix;
  if not found then return null; end if;
  n := s.next_number;
  while exists (select 1 from bills where business_id = s.business_id and bill_number = p_prefix || lpad(n::text, s.pad_width, '0')) loop
    n := n + 1;
  end loop;
  return p_prefix || lpad(n::text, s.pad_width, '0');
end $$;

create or replace function record_collection(p_items jsonb, p_date date, p_method text, p_reported_by text,
  p_assignment uuid, p_txn_ref text, p_notes text, p_idempotency_key text)
returns int language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := current_business_id(); it jsonb; v_bill bills%rowtype; v_bal numeric; v_amt numeric;
        v_pid uuid; n int := 0; i int := 0; v_ids uuid[];
begin
  if v_biz is null then raise exception 'NOT_AUTHORIZED'; end if;
  if p_method not in ('cash','upi','bank_transfer','cheque','other') then raise exception 'INVALID_METHOD'; end if;
  if coalesce(p_date, today_ist()) > today_ist() then raise exception 'FUTURE_DATE'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then raise exception 'NO_ITEMS'; end if;
  if p_assignment is not null and not exists (select 1 from collection_assignments where id = p_assignment and business_id = v_biz) then
    raise exception 'ASSIGNMENT_NOT_FOUND'; end if;
  if p_idempotency_key is not null and exists (select 1 from payments where business_id = v_biz
       and starts_with(idempotency_key, p_idempotency_key || '#')) then return 0; end if;
  -- Lock all bills in a stable order first so concurrent batches cannot deadlock or both overpay.
  select array_agg(distinct (e->>'bill_id')::uuid order by (e->>'bill_id')::uuid) into v_ids from jsonb_array_elements(p_items) e;
  perform 1 from bills where id = any(v_ids) and business_id = v_biz order by id for update;
  if (select count(*) from bills where id = any(v_ids) and business_id = v_biz) <> array_length(v_ids, 1) then raise exception 'BILL_NOT_FOUND'; end if;
  begin
    for it in select * from jsonb_array_elements(p_items) loop
      v_amt := (it->>'amount')::numeric;
      if v_amt is null or v_amt <= 0 or scale(v_amt) > 2 then raise exception 'INVALID_AMOUNT'; end if;
      select * into v_bill from bills where id = (it->>'bill_id')::uuid and business_id = v_biz;
      select balance into v_bal from bill_balances where bill_id = v_bill.id and business_id = v_biz;
      if v_amt > v_bal then raise exception 'OVERPAYMENT: % has balance % but % was entered', v_bill.bill_number, v_bal, v_amt; end if;
      i := i + 1;
      insert into payments(business_id, bill_id, amount, payment_date, method, reported_by, assignment_id, transaction_ref,
        verification_status, notes, idempotency_key, created_by)
      values (v_biz, v_bill.id, v_amt, coalesce(p_date, today_ist()), p_method, p_reported_by, p_assignment, p_txn_ref,
        case when p_method = 'cash' then 'not_applicable' else 'unverified' end, p_notes,
        case when p_idempotency_key is null then null else p_idempotency_key || '#' || i end, auth.uid())
      returning id into v_pid;
      perform audit('payment', v_pid, 'recorded', jsonb_build_object('bill', v_bill.bill_number, 'amount', v_amt, 'method', p_method));
      if (select balance from bill_balances where bill_id = v_bill.id and business_id = v_biz) = 0 then
        perform audit('bill', v_bill.id, 'archived', jsonb_build_object('bill_number', v_bill.bill_number)); end if;
      n := n + 1;
    end loop;
  exception when unique_violation then return 0;   -- concurrent retry with the same key: nothing duplicated
  end;
  return n;
end $$;

create or replace function reverse_payment(p_payment uuid, p_reason text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := current_business_id(); p payments%rowtype; v_id uuid; was_paid boolean;
begin
  if v_biz is null then raise exception 'NOT_AUTHORIZED'; end if;
  if p_reason is null or length(trim(p_reason)) < 3 then raise exception 'REASON_REQUIRED'; end if;
  perform 1 from payments where id = p_payment and business_id = v_biz and kind = 'payment' for update;
  select * into p from payments where id = p_payment and business_id = v_biz and kind = 'payment';
  if not found then raise exception 'PAYMENT_NOT_FOUND'; end if;
  perform 1 from bills where id = p.bill_id and business_id = v_biz for update;
  select is_archived into was_paid from bill_balances where bill_id = p.bill_id and business_id = v_biz;
  begin
    insert into payments(business_id, bill_id, kind, amount, payment_date, method, reverses_payment_id, reason, created_by)
    values (v_biz, p.bill_id, 'reversal', p.amount, today_ist(), p.method, p.id, trim(p_reason), auth.uid()) returning id into v_id;
  exception when unique_violation then raise exception 'ALREADY_REVERSED';
  end;
  perform audit('payment', v_id, 'reversed', jsonb_build_object('original', p.id, 'amount', p.amount), p_reason);
  if was_paid then perform audit('bill', p.bill_id, 'restored_to_active', jsonb_build_object('reversal', v_id), p_reason); end if;
  return v_id;
end $$;

create or replace function assign_bills(p_salesperson uuid, p_bills uuid[], p_notes text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := current_business_id(); v_id uuid; b uuid; v_bal numeric; v_ref text;
begin
  if v_biz is null then raise exception 'NOT_AUTHORIZED'; end if;
  if p_bills is null or array_length(p_bills, 1) is null then raise exception 'NO_BILLS'; end if;
  if not exists (select 1 from salespersons where id = p_salesperson and business_id = v_biz and active) then raise exception 'SALESPERSON_NOT_FOUND'; end if;
  perform 1 from bills where id = any(p_bills) and business_id = v_biz order by id for update;
  v_ref := 'A-' || to_char(now() at time zone 'Asia/Kolkata', 'YYMMDD') || '-' || substr(gen_random_uuid()::text, 1, 6);
  insert into collection_assignments(business_id, reference, salesperson_id, notes, created_by)
  values (v_biz, v_ref, p_salesperson, p_notes, auth.uid()) returning id into v_id;
  foreach b in array (select array_agg(distinct x) from unnest(p_bills) x) loop
    select balance into v_bal from bill_balances where bill_id = b and business_id = v_biz;
    if v_bal is null or v_bal <= 0 then raise exception 'BILL_NOT_ASSIGNABLE'; end if;
    begin insert into collection_assignment_items(assignment_id, bill_id, assigned_amount) values (v_id, b, v_bal);
    exception when unique_violation then raise exception 'ALREADY_ASSIGNED'; end;
  end loop;
  perform audit('assignment', v_id, 'created', jsonb_build_object('reference', v_ref, 'bills', p_bills));
  return v_id;
end $$;

-- Explicit "returned" action; payments are untouched.
create or replace function return_bill(p_bill uuid, p_reason text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := current_business_id(); v_item uuid;
begin
  if v_biz is null then raise exception 'NOT_AUTHORIZED'; end if;
  select i.id into v_item from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id
   where i.bill_id = p_bill and i.returned_at is null and a.business_id = v_biz for update of i;
  if v_item is null then raise exception 'NOT_ASSIGNED'; end if;
  update collection_assignment_items set returned_at = now(), return_reason = p_reason where id = v_item;
  perform audit('bill', p_bill, 'returned', jsonb_build_object('item', v_item), p_reason);
end $$;

-- Handover: cash and digital are tracked separately; this never marks any bill paid.
create or replace function record_handover(p_assignment uuid, p_salesperson uuid, p_date date, p_expected numeric,
  p_received numeric, p_digital_reported numeric, p_digital_verified numeric, p_notes text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := current_business_id(); v_id uuid; v_sp uuid := p_salesperson;
begin
  if v_biz is null then raise exception 'NOT_AUTHORIZED'; end if;
  if p_expected < 0 or p_received < 0 or p_digital_reported < 0 or p_digital_verified < 0
     or p_digital_verified > p_digital_reported then raise exception 'INVALID_AMOUNT'; end if;
  if p_assignment is not null then
    select salesperson_id into v_sp from collection_assignments where id = p_assignment and business_id = v_biz;
    if not found then raise exception 'ASSIGNMENT_NOT_FOUND'; end if;
  end if;
  if v_sp is null or not exists (select 1 from salespersons where id = v_sp and business_id = v_biz) then raise exception 'SALESPERSON_NOT_FOUND'; end if;
  insert into cash_handovers(business_id, assignment_id, salesperson_id, handover_date, expected_amount, received_amount,
    digital_reported, digital_verified, notes, resolution_status, created_by)
  values (v_biz, p_assignment, v_sp, coalesce(p_date, today_ist()), p_expected, p_received, p_digital_reported, p_digital_verified, p_notes,
    case when p_expected <= p_received and p_digital_reported = p_digital_verified then 'resolved' else 'open' end, auth.uid())
  returning id into v_id;
  perform audit('handover', v_id, 'recorded', jsonb_build_object('expected', p_expected, 'received', p_received,
    'shortfall', greatest(p_expected - p_received, 0)));
  return v_id;
end $$;

create or replace function resolve_handover(p_handover uuid, p_note text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if current_business_id() is null then raise exception 'NOT_AUTHORIZED'; end if;
  if p_note is null or length(trim(p_note)) < 3 then raise exception 'NOTE_REQUIRED'; end if;
  update cash_handovers set resolution_status = 'resolved', resolution_note = trim(p_note)
   where id = p_handover and business_id = current_business_id() and resolution_status = 'open';
  if not found then raise exception 'HANDOVER_NOT_FOUND'; end if;
  perform audit('handover', p_handover, 'resolved', null, p_note);
end $$;

-- 5. Execute permissions: only signed-in users; helpers are internal.
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function create_bill(text,bigint,int,numeric,date,date,text), suggest_next_bill_number(text),
  record_collection(jsonb,date,text,text,uuid,text,text,text), reverse_payment(uuid,text), assign_bills(uuid,uuid[],text),
  return_bill(uuid,text), record_handover(uuid,uuid,date,numeric,numeric,numeric,numeric,text), resolve_handover(uuid,text)
  to authenticated;
grant execute on function current_business_id() to authenticated;  -- required by RLS policies

-- 0003: salesperson accounts, invitations, assignment lifecycle, collection submissions with owner verification,
-- corrections, returns, handovers with reconciliation, customers, role-aware authorization.
-- Additive on top of 0001/0002 (which are unchanged). Development-only data assumption: see README "Migration 0003".
-- Dev-data transformations are deterministic and are marked "DEV DATA" below.

-- =====================================================================================
-- 1. Generic guards
-- =====================================================================================
create or replace function forbid_mutation() returns trigger language plpgsql set search_path = pg_catalog as $$
begin raise exception 'IMMUTABLE_RECORD: % on % is not allowed', tg_op, tg_table_name using errcode = '42501'; end $$;

create or replace function forbid_delete() returns trigger language plpgsql set search_path = pg_catalog as $$
begin raise exception 'IMMUTABLE_RECORD: delete on % is not allowed', tg_table_name using errcode = '42501'; end $$;

-- The financial ledger and audit log can never be updated or deleted, even by definer functions or a superuser session.
drop trigger if exists payments_immutable on payments;
create trigger payments_immutable before update or delete on payments for each row execute function forbid_mutation();
drop trigger if exists audit_immutable on audit_logs;
create trigger audit_immutable before update or delete on audit_logs for each row execute function forbid_mutation();

-- =====================================================================================
-- 2. Profiles: roles, active flag, salesperson link (database-enforced)
-- =====================================================================================
do $$ declare c text; begin
  for c in select conname from pg_constraint where conrelid = 'profiles'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%role%' loop
    execute format('alter table profiles drop constraint %I', c);
  end loop;
end $$;
alter table profiles add column if not exists salesperson_id uuid;
alter table profiles add column if not exists active boolean not null default true;
alter table profiles add constraint profiles_role_chk check (role in ('owner','salesperson'));
alter table profiles add constraint profiles_role_sp_chk check (
  (role = 'owner' and salesperson_id is null) or (role = 'salesperson' and salesperson_id is not null));
-- Composite FK: the salesperson record must belong to the SAME business as the profile.
alter table profiles add constraint profiles_sp_biz_fk foreign key (salesperson_id, business_id) references salespersons(id, business_id);
create unique index if not exists profiles_salesperson_uk on profiles (salesperson_id) where salesperson_id is not null;

-- Identity columns are frozen. Only `active` may change (through definer functions).
create or replace function profiles_freeze_identity() returns trigger language plpgsql set search_path = pg_catalog as $$
begin
  if new.user_id is distinct from old.user_id or new.business_id is distinct from old.business_id
     or new.role is distinct from old.role or new.salesperson_id is distinct from old.salesperson_id then
    raise exception 'PROFILE_IDENTITY_IMMUTABLE' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists profiles_freeze on profiles;
create trigger profiles_freeze before update on profiles for each row execute function profiles_freeze_identity();

-- Salesperson columns needed by the helpers below.
alter table salespersons add column if not exists email text;
alter table salespersons add column if not exists can_view_customer_balances boolean not null default false;
alter table salespersons add column if not exists deactivated_at timestamptz;
alter table salespersons add constraint sp_email_norm_chk check (email is null or email = lower(trim(email)));

-- =====================================================================================
-- 3. Authorization context (fail closed)
-- =====================================================================================
-- OWNER context only. Redefined: previously returned a business for ANY profile. Every pre-existing policy and
-- function that calls it therefore becomes owner-only (active owner) automatically.
create or replace function current_business_id() returns uuid language sql stable security definer set search_path = public, pg_temp as
$$ select business_id from profiles where user_id = auth.uid() and role = 'owner' and active $$;

-- SALESPERSON context: profile active AND salesperson record active AND same business.
create or replace function current_sp_id() returns uuid language sql stable security definer set search_path = public, pg_temp as
$$ select p.salesperson_id from profiles p join salespersons s on s.id = p.salesperson_id and s.business_id = p.business_id
   where p.user_id = auth.uid() and p.role = 'salesperson' and p.active and s.active $$;
create or replace function current_sp_business_id() returns uuid language sql stable security definer set search_path = public, pg_temp as
$$ select p.business_id from profiles p join salespersons s on s.id = p.salesperson_id and s.business_id = p.business_id
   where p.user_id = auth.uid() and p.role = 'salesperson' and p.active and s.active $$;

-- For the app's guards. Returns null when there is no profile. `active` reflects BOTH profile and salesperson record.
create or replace function whoami() returns jsonb language sql stable security definer set search_path = public, pg_temp as
$$ select jsonb_build_object('user_id', p.user_id, 'role', p.role, 'business_id', p.business_id, 'salesperson_id', p.salesperson_id,
     'active', (p.active and coalesce(s.active, true)), 'name', s.name, 'can_view_customer_balances', coalesce(s.can_view_customer_balances, false))
   from profiles p left join salespersons s on s.id = p.salesperson_id and s.business_id = p.business_id
   where p.user_id = auth.uid() $$;

-- =====================================================================================
-- 4. Audit: actor role, previous values, request context; server-side actor only
-- =====================================================================================
alter table audit_logs add column if not exists actor_role text;
alter table audit_logs add column if not exists context jsonb;

create or replace function audit_as(p_business uuid, p_actor uuid, p_role text, p_entity text, p_id uuid, p_action text,
  p_prev jsonb, p_new jsonb, p_reason text, p_ctx jsonb default null) returns void
language sql security definer set search_path = public, pg_temp as $$
  insert into audit_logs(business_id, user_id, actor_role, entity_type, entity_id, action, previous_values, new_values, reason, context)
  values (p_business, p_actor, p_role, p_entity, p_id, p_action, p_prev, p_new, p_reason, p_ctx) $$;

create or replace function audit_event(p_entity text, p_id uuid, p_action text, p_prev jsonb, p_new jsonb, p_reason text default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_role text; v_biz uuid;
begin
  select role, business_id into v_role, v_biz from profiles where user_id = auth.uid();
  if v_biz is null then raise exception 'NOT_AUTHORIZED'; end if;
  perform audit_as(v_biz, auth.uid(), v_role, p_entity, p_id, p_action, p_prev, p_new, p_reason);
end $$;

-- Back-compat wrapper (old signature) now records actor role too.
create or replace function audit(p_entity text, p_id uuid, p_action text, p_new jsonb, p_reason text default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin perform audit_event(p_entity, p_id, p_action, null, p_new, p_reason); end $$;

-- =====================================================================================
-- 5. Salespersons
-- =====================================================================================
-- No direct client writes any more: rename / deactivate / visibility are owner RPCs.
drop policy if exists sp_ins on salespersons;
drop policy if exists sp_upd on salespersons;
revoke insert, update on salespersons from authenticated;
create policy sp_self_sel on salespersons for select using (id = current_sp_id());

-- Owner may read profiles of their own business (to show account status); everyone reads their own.
create policy pr_owner_sel on profiles for select using (business_id = current_business_id());

-- =====================================================================================
-- 6. Customers
-- =====================================================================================
create table customers (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references business_profiles(id),
  name text not null check (length(trim(name)) > 0),
  phone text, email text, address text, notes text,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique (id, business_id));
alter table bills add column if not exists customer_id uuid;
alter table bills add constraint bills_customer_biz_fk foreign key (customer_id, business_id) references customers(id, business_id);
create index bills_customer_idx on bills (customer_id) where customer_id is not null;

-- =====================================================================================
-- 7. Assignment item lifecycle (explicit release tracking)
-- =====================================================================================
alter table collection_assignment_items add column if not exists status text not null default 'active';
alter table collection_assignment_items add column if not exists released_at timestamptz;
alter table collection_assignment_items add column if not exists release_reason text;
alter table collection_assignment_items add column if not exists released_by uuid;
alter table collection_assignment_items add constraint cai_status_chk check (status in ('active','pending_return','closed','released'));
alter table collection_assignment_items add constraint cai_reason_chk check (release_reason is null or release_reason in ('paid','returned','reassigned','deactivated'));
-- DEV DATA: map legacy returned_at -> explicit release, and close items whose bill is already paid.
update collection_assignment_items set released_at = returned_at, release_reason = 'returned', status = 'released'
 where returned_at is not null and released_at is null;
update collection_assignment_items i set released_at = now(), release_reason = 'paid', status = 'closed'
 where i.released_at is null and (select balance from bill_balances b where b.bill_id = i.bill_id) <= 0;
alter table collection_assignment_items add constraint cai_lifecycle_chk check (
  (released_at is null and release_reason is null and status in ('active','pending_return'))
  or (released_at is not null and release_reason is not null and status in ('closed','released')));
alter table collection_assignment_items add constraint cai_returned_chk check (returned_at is null or released_at is not null);
drop index if exists one_active_assignment_per_bill;
create unique index one_active_assignment_per_bill on collection_assignment_items (bill_id) where released_at is null;
update collection_assignments a set status = 'closed'
 where status = 'open' and not exists (select 1 from collection_assignment_items i where i.assignment_id = a.id and i.released_at is null);

-- Same columns as 0002 (customer_id appended); "active assignment" now means released_at is null.
create or replace view bill_balances with (security_invoker = true) as
select b.id as bill_id, b.business_id, b.bill_number, b.series_prefix, b.amount, b.bill_date, b.due_date,
  coalesce(p.net, 0)::numeric(14,2) as collected,
  (b.amount - coalesce(p.net, 0))::numeric(14,2) as balance,
  case when coalesce(p.net,0) = 0 then 'unpaid' when b.amount - p.net <= 0 then 'paid' else 'partial' end as payment_status,
  case when b.amount - coalesce(p.net,0) <= 0 then p.last_paid end as paid_date,
  case when b.amount - coalesce(p.net,0) <= 0 then (p.last_paid + make_interval(months => bp.archive_retention_months))::date end as retention_until,
  (b.amount - coalesce(p.net,0) <= 0) as is_archived, a.assignment_id, a.salesperson_id, b.customer_id
from bills b join business_profiles bp on bp.id = b.business_id
left join lateral (
  select sum(case when x.kind = 'payment' then x.amount else -x.amount end) as net,
         max(x.payment_date) filter (where x.kind = 'payment' and not exists
           (select 1 from payments r where r.reverses_payment_id = x.id)) as last_paid
  from payments x where x.bill_id = b.id) p on true
left join lateral (
  select i.assignment_id, ca.salesperson_id from collection_assignment_items i
  join collection_assignments ca on ca.id = i.assignment_id
  where i.bill_id = b.id and i.released_at is null limit 1) a on true;

-- =====================================================================================
-- 8. Collection submissions (pending ledger entries) and payments links
-- =====================================================================================
create table collection_submissions (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references business_profiles(id),
  bill_id uuid not null,
  assignment_id uuid not null,
  assignment_item_id uuid not null references collection_assignment_items(id),
  salesperson_id uuid not null,
  amount numeric(14,2) not null check (amount > 0),
  method text not null check (method in ('cash','upi','bank_transfer','cheque','other')),
  payment_date date not null,
  transaction_ref text check (transaction_ref is null or length(transaction_ref) <= 100),
  notes text check (notes is null or length(notes) <= 500),
  status text not null default 'pending' check (status in ('pending','verified','rejected')),
  idempotency_key text not null check (length(idempotency_key) between 8 and 100),
  request_hash text not null,
  submitted_by uuid not null references auth.users(id),
  submitted_at timestamptz not null default now(),
  verified_by uuid references auth.users(id), verified_at timestamptz,
  rejected_by uuid references auth.users(id), rejected_at timestamptz, rejection_reason text,
  corrected_at timestamptz,
  unique (id, business_id),
  unique (salesperson_id, idempotency_key),
  foreign key (bill_id, business_id) references bills(id, business_id),
  foreign key (assignment_id, business_id) references collection_assignments(id, business_id),
  foreign key (salesperson_id, business_id) references salespersons(id, business_id),
  check ((status = 'pending' and verified_by is null and verified_at is null and rejected_by is null and rejected_at is null and rejection_reason is null)
      or (status = 'verified' and verified_by is not null and verified_at is not null and rejected_at is null and rejection_reason is null)
      or (status = 'rejected' and rejected_by is not null and rejected_at is not null and length(trim(rejection_reason)) >= 3 and verified_at is null)));
create index submissions_bill_pending_idx on collection_submissions (bill_id) where status = 'pending';
create index submissions_sp_idx on collection_submissions (salesperson_id, submitted_at desc);

alter table payments add column if not exists submission_id uuid unique references collection_submissions(id);
alter table payments add column if not exists salesperson_id uuid;
alter table payments add constraint pay_sp_biz_fk foreign key (salesperson_id, business_id) references salespersons(id, business_id);
create index payments_sp_idx on payments (salesperson_id) where salesperson_id is not null;

-- Idempotency register for the owner's multi-bill entry (same key + same request = same answer; different request = conflict).
create table collection_requests (
  business_id uuid not null references business_profiles(id),
  idempotency_key text not null check (length(idempotency_key) between 8 and 100),
  request_hash text not null,
  result jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  primary key (business_id, idempotency_key));

create table payment_correction_requests (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references business_profiles(id),
  submission_id uuid not null,
  salesperson_id uuid not null,
  original_amount numeric(14,2) not null, original_method text not null, original_payment_date date not null,
  original_transaction_ref text, original_notes text,
  requested_amount numeric(14,2) check (requested_amount is null or requested_amount > 0),
  requested_method text check (requested_method is null or requested_method in ('cash','upi','bank_transfer','cheque','other')),
  requested_payment_date date, requested_transaction_ref text, requested_notes text,
  reason text not null check (length(trim(reason)) >= 3),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  requested_by uuid not null references auth.users(id), requested_at timestamptz not null default now(),
  decided_by uuid references auth.users(id), decided_at timestamptz, decision_note text,
  foreign key (submission_id, business_id) references collection_submissions(id, business_id),
  foreign key (salesperson_id, business_id) references salespersons(id, business_id),
  check (requested_amount is not null or requested_method is not null or requested_payment_date is not null
         or requested_transaction_ref is not null or requested_notes is not null),
  check ((status = 'pending' and decided_at is null) or (status <> 'pending' and decided_at is not null and decided_by is not null)));
create unique index one_pending_correction_per_submission on payment_correction_requests (submission_id) where status = 'pending';

create table return_requests (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references business_profiles(id),
  bill_id uuid not null,
  assignment_id uuid not null,
  assignment_item_id uuid not null references collection_assignment_items(id),
  salesperson_id uuid not null,
  reason text not null check (length(trim(reason)) >= 3),
  status text not null default 'pending' check (status in ('pending','approved','rejected','cancelled')),
  requested_by uuid not null references auth.users(id), requested_at timestamptz not null default now(),
  decided_by uuid references auth.users(id), decided_at timestamptz, decision_note text,
  foreign key (bill_id, business_id) references bills(id, business_id),
  foreign key (assignment_id, business_id) references collection_assignments(id, business_id),
  foreign key (salesperson_id, business_id) references salespersons(id, business_id),
  check ((status = 'pending' and decided_at is null) or (status <> 'pending' and decided_at is not null)),
  check (status <> 'rejected' or length(trim(coalesce(decision_note,''))) >= 3));
create unique index one_pending_return_per_item on return_requests (assignment_item_id) where status = 'pending';

-- =====================================================================================
-- 9. Invitations
-- =====================================================================================
create table salesperson_invitations (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references business_profiles(id),
  salesperson_id uuid not null,
  email text not null check (email = lower(trim(email)) and length(email) <= 254),
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  status text not null default 'pending' check (status in ('pending','accepted','expired','revoked')),
  expires_at timestamptz not null,
  created_by uuid not null references auth.users(id), created_at timestamptz not null default now(),
  accepted_at timestamptz, accepted_user_id uuid references auth.users(id),
  revoked_at timestamptz, revoked_by uuid references auth.users(id), revoke_reason text,
  foreign key (salesperson_id, business_id) references salespersons(id, business_id),
  check ((status = 'accepted') = (accepted_at is not null)),
  check ((status = 'revoked') = (revoked_at is not null)));
create unique index inv_one_pending_per_sp on salesperson_invitations (salesperson_id) where status = 'pending';
create unique index inv_one_pending_per_email on salesperson_invitations (email) where status = 'pending';
create unique index inv_one_accepted_per_sp on salesperson_invitations (salesperson_id) where status = 'accepted';
create unique index inv_one_accepted_per_email on salesperson_invitations (email) where status = 'accepted';

-- =====================================================================================
-- 10. Handovers (extends 0002 columns; legacy column meaning is documented, not renamed)
--     expected_amount = expected cash | received_amount = CONFIRMED cash | digital_reported = reported digital
--     digital_verified = CONFIRMED digital (0 until the owner confirms)
-- =====================================================================================
alter table cash_handovers drop constraint if exists ho_digital_chk;
alter table cash_handovers
  add column if not exists mode text not null default 'assignment' check (mode in ('assignment','period')),
  add column if not exists period_from date, add column if not exists period_to date,
  add column if not exists status text not null default 'submitted' check (status in ('draft','submitted','disputed','confirmed','resolved')),
  add column if not exists cash_verified numeric(14,2) not null default 0 check (cash_verified >= 0),
  add column if not exists cash_pending numeric(14,2) not null default 0 check (cash_pending >= 0),
  add column if not exists cash_reported numeric(14,2) not null default 0 check (cash_reported >= 0),
  add column if not exists digital_expected numeric(14,2) not null default 0 check (digital_expected >= 0),
  add column if not exists digital_system_verified numeric(14,2) not null default 0 check (digital_system_verified >= 0),
  add column if not exists digital_pending numeric(14,2) not null default 0 check (digital_pending >= 0),
  add column if not exists cash_discrepancy numeric(14,2),
  add column if not exists digital_discrepancy numeric(14,2),
  add column if not exists discrepancy_reason text,
  add column if not exists submitted_at timestamptz,
  add column if not exists confirmed_by uuid references auth.users(id), add column if not exists confirmed_at timestamptz,
  add column if not exists resolved_by uuid references auth.users(id), add column if not exists resolved_at timestamptz;
-- DEV DATA: map legacy rows deterministically.
update cash_handovers set
  mode = case when assignment_id is not null then 'assignment' else 'period' end,
  period_from = case when assignment_id is null then handover_date end, period_to = case when assignment_id is null then handover_date end,
  status = case when resolution_status = 'resolved' and resolution_note is not null then 'resolved'
                when resolution_status = 'resolved' then 'confirmed' else 'disputed' end,
  cash_reported = received_amount, digital_expected = digital_reported, submitted_at = created_at, confirmed_at = created_at, confirmed_by = created_by,
  cash_discrepancy = expected_amount - received_amount, digital_discrepancy = digital_reported - digital_verified
 where status = 'submitted' and confirmed_at is null;
alter table cash_handovers add constraint ho_mode_chk check (
  (mode = 'assignment' and assignment_id is not null) or (mode = 'period' and period_from is not null and period_to is not null and period_from <= period_to));
create index handovers_sp_idx on cash_handovers (salesperson_id, created_at desc);

create table reconciliation_items (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references business_profiles(id),
  handover_id uuid not null references cash_handovers(id),
  payment_id uuid not null references payments(id),
  reversal_id uuid not null unique references payments(id),
  salesperson_id uuid,
  method text not null, channel text not null check (channel in ('cash','digital')),
  amount numeric(14,2) not null check (amount > 0),
  status text not null default 'open' check (status in ('open','resolved')),
  resolution_note text, resolved_by uuid references auth.users(id), resolved_at timestamptz,
  created_at timestamptz not null default now(), created_by uuid references auth.users(id),
  foreign key (salesperson_id, business_id) references salespersons(id, business_id),
  check ((status = 'open' and resolved_at is null) or (status = 'resolved' and resolved_at is not null and length(trim(resolution_note)) >= 3)));
-- A reversal creates at most one item per handover (reversal_id unique would block multiples; use composite instead).
alter table reconciliation_items drop constraint reconciliation_items_reversal_id_key;
create unique index recon_one_per_handover_reversal on reconciliation_items (handover_id, reversal_id);

-- No deletes on workflow history.
do $$ declare t text; begin
  foreach t in array array['collection_submissions','payment_correction_requests','return_requests','salesperson_invitations','reconciliation_items','cash_handovers','collection_requests','collection_assignment_items','collection_assignments'] loop
    execute format('drop trigger if exists %I on %I', t || '_nodelete', t);
    execute format('create trigger %I before delete on %I for each row execute function forbid_delete()', t || '_nodelete', t);
  end loop;
end $$;

-- =====================================================================================
-- 11. Internal helpers (not executable by clients)
-- =====================================================================================
create or replace function _need_owner() returns uuid language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v uuid := current_business_id();
begin if v is null then raise exception 'NOT_AUTHORIZED'; end if; return v; end $$;

create or replace function _need_sp() returns uuid language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v uuid := current_sp_id();
begin if v is null then raise exception 'NOT_AUTHORIZED'; end if; return v; end $$;

-- Exact-money validation: positive, at most 2 decimals. Never rounds.
create or replace function _money(p numeric, p_allow_zero boolean default false) returns numeric language plpgsql immutable set search_path = pg_catalog as $$
begin
  if p is null or p < 0 or (p = 0 and not p_allow_zero) or scale(p) > 2 or p >= 1e12 then raise exception 'INVALID_AMOUNT'; end if;
  return p;
end $$;

create or replace function _reserved(p_bill uuid, p_exclude uuid default null) returns numeric language sql security definer set search_path = public, pg_temp as
$$ select coalesce(sum(amount), 0) from collection_submissions where bill_id = p_bill and status = 'pending' and id is distinct from p_exclude $$;

create or replace function _close_assignment_if_done(p_assignment uuid) returns void language sql security definer set search_path = public, pg_temp as
$$ update collection_assignments a set status = 'closed' where a.id = p_assignment and a.status = 'open'
   and not exists (select 1 from collection_assignment_items i where i.assignment_id = a.id and i.released_at is null) $$;

-- Release an active item with an explicit reason; cancels any pending return request on it; closes the assignment when empty.
create or replace function _release_item(p_item uuid, p_reason text, p_actor uuid, p_detail text default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_asg uuid;
begin
  update collection_assignment_items set
    status = case when p_reason = 'paid' then 'closed' else 'released' end, released_at = now(), release_reason = p_reason, released_by = p_actor,
    returned_at = case when p_reason = 'returned' then now() else returned_at end,
    return_reason = case when p_reason = 'returned' then p_detail else return_reason end
  where id = p_item and released_at is null returning assignment_id into v_asg;
  if v_asg is null then return; end if;
  perform audit_event('assignment_item', p_item, 'assignment_released', jsonb_build_object('status', 'active'), jsonb_build_object('release_reason', p_reason), p_detail);
  update return_requests set status = 'cancelled', decided_at = now(), decided_by = p_actor,
         decision_note = coalesce(decision_note, 'Assignment released: ' || p_reason)
   where assignment_item_id = p_item and status = 'pending';
  perform _close_assignment_if_done(v_asg);
end $$;

-- After any verified payment: if the verified balance reached zero, close the active assignment item ("paid").
create or replace function _settle_if_paid(p_bill uuid, p_biz uuid) returns boolean language plpgsql security definer set search_path = public, pg_temp as $$
declare v_item uuid; v_num text;
begin
  if (select balance from bill_balances where bill_id = p_bill and business_id = p_biz) > 0 then return false; end if;
  select i.id into v_item from collection_assignment_items i where i.bill_id = p_bill and i.released_at is null;
  if v_item is not null then perform _release_item(v_item, 'paid', auth.uid()); end if;
  select bill_number into v_num from bills where id = p_bill;
  perform audit_event('bill', p_bill, 'archived', null, jsonb_build_object('bill_number', v_num));
  return true;
end $$;

-- =====================================================================================
-- 12. Bill numbers (fixes lpad(x,0) = '' and truncation on rollover; bounded suggestion loop)
-- =====================================================================================
create or replace function bill_fmt(p_prefix text, p_n bigint, p_width int) returns text language sql immutable set search_path = pg_catalog as
$$ select coalesce(p_prefix, '') || case when p_width > length(p_n::text) then lpad(p_n::text, p_width, '0') else p_n::text end $$;

create or replace function create_bill(p_prefix text, p_number bigint, p_pad int, p_amount numeric,
  p_bill_date date, p_due date, p_notes text)
returns table (bill_id uuid, bill_number text, next_suggestion text)
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_pre text := coalesce(p_prefix, ''); v_num text; v_id uuid;
begin
  perform _money(p_amount);
  if p_number is null or p_number < 0 or p_number >= 1000000000000000 or p_pad is null or p_pad < 0 or p_pad > 12
     or length(v_pre) > 20 then raise exception 'INVALID_NUMBER'; end if;
  if p_due is not null and p_due < coalesce(p_bill_date, today_ist()) then raise exception 'INVALID_DUE_DATE'; end if;
  perform pg_advisory_xact_lock(hashtextextended(v_biz::text || '|' || v_pre, 0));   -- serialises series counter updates
  v_num := bill_fmt(v_pre, p_number, p_pad);
  begin
    insert into bills(business_id, bill_number, series_prefix, amount, bill_date, due_date, notes, created_by)
    values (v_biz, v_num, v_pre, p_amount, coalesce(p_bill_date, today_ist()), p_due, p_notes, auth.uid()) returning id into v_id;
  exception when unique_violation then raise exception 'DUPLICATE_BILL: %', v_num;
  end;
  insert into bill_series(business_id, prefix, pad_width, next_number) values (v_biz, v_pre, p_pad, p_number + 1)
  on conflict (business_id, prefix) do update set next_number = excluded.next_number, pad_width = excluded.pad_width, updated_at = now();
  perform audit_event('bill', v_id, 'created', null, jsonb_build_object('bill_number', v_num, 'amount', p_amount));
  return query select v_id, v_num, suggest_next_bill_number(v_pre);
end $$;

create or replace function suggest_next_bill_number(p_prefix text) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare s bill_series%rowtype; n bigint; v_biz uuid := _need_owner(); skips int := 0; v_limit int;
begin
  select * into s from bill_series where business_id = v_biz and prefix = coalesce(p_prefix, '');
  if not found then return null; end if;
  n := s.next_number;
  -- Each skipped number is a distinct existing bill, so skips can never exceed the number of bills in the business.
  select count(*) into v_limit from bills where business_id = v_biz;
  while exists (select 1 from bills where business_id = v_biz and bill_number = bill_fmt(s.prefix, n, s.pad_width)) loop
    n := n + 1; skips := skips + 1;
    if skips > v_limit then raise exception 'SERIES_EXHAUSTED'; end if;
  end loop;
  return bill_fmt(s.prefix, n, s.pad_width);
end $$;

-- =====================================================================================
-- 13. Customers
-- =====================================================================================
create or replace function create_customer(p_name text, p_phone text, p_email text, p_address text, p_notes text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_id uuid;
begin
  if p_name is null or length(trim(p_name)) = 0 or length(p_name) > 200 then raise exception 'NAME_REQUIRED'; end if;
  insert into customers(business_id, name, phone, email, address, notes)
  values (v_biz, trim(p_name), nullif(trim(p_phone),''), nullif(trim(p_email),''), nullif(trim(p_address),''), nullif(trim(p_notes),'')) returning id into v_id;
  perform audit_event('customer', v_id, 'created', null, jsonb_build_object('name', trim(p_name)));
  return v_id;
end $$;

create or replace function update_customer(p_id uuid, p_name text, p_phone text, p_email text, p_address text, p_notes text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); o customers%rowtype;
begin
  if p_name is null or length(trim(p_name)) = 0 or length(p_name) > 200 then raise exception 'NAME_REQUIRED'; end if;
  select * into o from customers where id = p_id and business_id = v_biz for update;
  if not found then raise exception 'CUSTOMER_NOT_FOUND'; end if;
  update customers set name = trim(p_name), phone = nullif(trim(p_phone),''), email = nullif(trim(p_email),''),
    address = nullif(trim(p_address),''), notes = nullif(trim(p_notes),''), updated_at = now() where id = p_id;
  perform audit_event('customer', p_id, 'updated', jsonb_build_object('name', o.name), jsonb_build_object('name', trim(p_name)));
end $$;

create or replace function set_bill_customer(p_bill uuid, p_customer uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); o uuid;
begin
  select customer_id into o from bills where id = p_bill and business_id = v_biz for update;
  if not found then raise exception 'BILL_NOT_FOUND'; end if;
  if p_customer is not null and not exists (select 1 from customers where id = p_customer and business_id = v_biz) then raise exception 'CUSTOMER_NOT_FOUND'; end if;
  update bills set customer_id = p_customer, updated_at = now() where id = p_bill;
  perform audit_event('bill', p_bill, 'customer_set', jsonb_build_object('customer_id', o), jsonb_build_object('customer_id', p_customer));
end $$;

-- =====================================================================================
-- 14. Salesperson management
-- =====================================================================================
create or replace function create_salesperson(p_name text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_id uuid;
begin
  if p_name is null or length(trim(p_name)) = 0 or length(p_name) > 200 then raise exception 'NAME_REQUIRED'; end if;
  insert into salespersons(business_id, name) values (v_biz, trim(p_name)) returning id into v_id;
  perform audit_event('salesperson', v_id, 'salesperson_created', null, jsonb_build_object('name', trim(p_name)));
  return v_id;
end $$;

create or replace function rename_salesperson(p_id uuid, p_name text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); o text;
begin
  if p_name is null or length(trim(p_name)) = 0 or length(p_name) > 200 then raise exception 'NAME_REQUIRED'; end if;
  select name into o from salespersons where id = p_id and business_id = v_biz for update;
  if not found then raise exception 'SALESPERSON_NOT_FOUND'; end if;
  update salespersons set name = trim(p_name) where id = p_id;
  perform audit_event('salesperson', p_id, 'salesperson_renamed', jsonb_build_object('name', o), jsonb_build_object('name', trim(p_name)));
end $$;

create or replace function set_customer_visibility(p_id uuid, p_enabled boolean) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); o boolean;
begin
  select can_view_customer_balances into o from salespersons where id = p_id and business_id = v_biz for update;
  if not found then raise exception 'SALESPERSON_NOT_FOUND'; end if;
  update salespersons set can_view_customer_balances = coalesce(p_enabled, false) where id = p_id;
  perform audit_event('salesperson', p_id, case when p_enabled then 'customer_visibility_enabled' else 'customer_visibility_disabled' end,
    jsonb_build_object('enabled', o), jsonb_build_object('enabled', coalesce(p_enabled, false)));
end $$;

-- Deactivate: lock salesperson, then each of their bills (id order). Pending submissions/corrections/handovers are untouched.
create or replace function deactivate_salesperson(p_id uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); sp salespersons%rowtype; it record; v_released int := 0;
begin
  select * into sp from salespersons where id = p_id and business_id = v_biz for update;
  if not found then raise exception 'SALESPERSON_NOT_FOUND'; end if;
  if not sp.active then raise exception 'ALREADY_INACTIVE'; end if;
  update salespersons set active = false, deactivated_at = now() where id = p_id;
  update profiles set active = false where salesperson_id = p_id and business_id = v_biz;
  update salesperson_invitations set status = 'revoked', revoked_at = now(), revoked_by = auth.uid(), revoke_reason = 'salesperson_deactivated'
   where salesperson_id = p_id and status = 'pending';
  for it in select i.id as item_id, i.bill_id from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id
            where a.salesperson_id = p_id and a.business_id = v_biz and i.released_at is null order by i.bill_id loop
    perform 1 from bills where id = it.bill_id for update;
    perform _release_item(it.item_id, 'deactivated', auth.uid());
    v_released := v_released + 1;
  end loop;
  perform audit_event('salesperson', p_id, 'salesperson_deactivated', jsonb_build_object('active', true),
    jsonb_build_object('active', false, 'released_bills', v_released), p_reason);
  return jsonb_build_object('released_bills', v_released);
end $$;

create or replace function reactivate_salesperson(p_id uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); sp salespersons%rowtype;
begin
  select * into sp from salespersons where id = p_id and business_id = v_biz for update;
  if not found then raise exception 'SALESPERSON_NOT_FOUND'; end if;
  if sp.active then raise exception 'ALREADY_ACTIVE'; end if;
  update salespersons set active = true, deactivated_at = null where id = p_id;
  update profiles set active = true where salesperson_id = p_id and business_id = v_biz;
  perform audit_event('salesperson', p_id, 'salesperson_activated', jsonb_build_object('active', false), jsonb_build_object('active', true));
end $$;

-- =====================================================================================
-- 15. Invitations
-- =====================================================================================
create or replace function create_invitation(p_salesperson uuid, p_email text, p_token_hash text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_email text := lower(trim(coalesce(p_email, ''))); sp salespersons%rowtype;
        v_old uuid; v_id uuid; v_exp timestamptz := now() + interval '7 days';
begin
  if v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' or length(v_email) > 254 then raise exception 'INVALID_EMAIL'; end if;
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then raise exception 'INVALID_TOKEN'; end if;
  select * into sp from salespersons where id = p_salesperson and business_id = v_biz for update;
  if not found then raise exception 'SALESPERSON_NOT_FOUND'; end if;
  if not sp.active then raise exception 'SALESPERSON_INACTIVE'; end if;
  if exists (select 1 from profiles where salesperson_id = sp.id) then raise exception 'ALREADY_HAS_ACCOUNT'; end if;
  -- One email belongs to at most one business, and owners can never be invited as salespeople.
  if exists (select 1 from auth.users u join profiles p on p.user_id = u.id where lower(u.email) = v_email) then raise exception 'EMAIL_IN_USE'; end if;
  update salesperson_invitations set status = 'expired' where status = 'pending' and expires_at <= now() and (salesperson_id = sp.id or email = v_email);
  if exists (select 1 from salesperson_invitations where email = v_email and salesperson_id <> sp.id and status in ('pending','accepted')) then raise exception 'EMAIL_IN_USE'; end if;
  update salesperson_invitations set status = 'revoked', revoked_at = now(), revoked_by = auth.uid(), revoke_reason = 'resent'
   where salesperson_id = sp.id and status = 'pending' returning id into v_old;
  begin
    insert into salesperson_invitations(business_id, salesperson_id, email, token_hash, expires_at, created_by)
    values (v_biz, sp.id, v_email, p_token_hash, v_exp, auth.uid()) returning id into v_id;
  exception when unique_violation then raise exception 'DUPLICATE_INVITATION';
  end;
  update salespersons set email = v_email where id = sp.id;
  perform audit_event('invitation', v_id, case when v_old is null then 'invitation_created' else 'invitation_resent' end,
    case when v_old is null then null else jsonb_build_object('replaced_invitation', v_old) end,
    jsonb_build_object('salesperson_id', sp.id, 'email', v_email, 'expires_at', v_exp));
  return jsonb_build_object('invitation_id', v_id, 'expires_at', v_exp, 'email', v_email, 'resent', v_old is not null);
end $$;

create or replace function revoke_invitation(p_invitation uuid, p_reason text default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); inv salesperson_invitations%rowtype;
begin
  select * into inv from salesperson_invitations where id = p_invitation and business_id = v_biz for update;
  if not found then raise exception 'INVITATION_NOT_FOUND'; end if;
  if inv.status <> 'pending' then raise exception 'INVITATION_NOT_PENDING'; end if;
  update salesperson_invitations set status = 'revoked', revoked_at = now(), revoked_by = auth.uid(), revoke_reason = coalesce(p_reason, 'revoked_by_owner') where id = inv.id;
  perform audit_event('invitation', inv.id, 'invitation_revoked', jsonb_build_object('status', 'pending'), jsonb_build_object('status', 'revoked'), p_reason);
end $$;

-- Service-role only (called by the server-side invitation page; never by browsers).
create or replace function invitation_lookup(p_token_hash text) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare inv salesperson_invitations%rowtype; sp salespersons%rowtype; bn text;
begin
  select * into inv from salesperson_invitations where token_hash = p_token_hash;
  if not found then return jsonb_build_object('valid', false, 'code', 'INVALID'); end if;
  if inv.status = 'accepted' then return jsonb_build_object('valid', false, 'code', 'ACCEPTED'); end if;
  if inv.status = 'revoked' then return jsonb_build_object('valid', false, 'code', 'REVOKED'); end if;
  if inv.status = 'expired' or inv.expires_at <= now() then return jsonb_build_object('valid', false, 'code', 'EXPIRED'); end if;
  select * into sp from salespersons where id = inv.salesperson_id and business_id = inv.business_id;
  if not found or not sp.active then return jsonb_build_object('valid', false, 'code', 'SALESPERSON_INACTIVE'); end if;
  select name into bn from business_profiles where id = inv.business_id;
  return jsonb_build_object('valid', true, 'email', inv.email, 'salesperson_name', sp.name, 'business_name', bn);
end $$;

-- Atomic acceptance: row lock on the invitation; every check repeated inside the transaction.
create or replace function accept_invitation(p_token_hash text, p_user uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare inv salesperson_invitations%rowtype; sp salespersons%rowtype; u_email text;
begin
  select * into inv from salesperson_invitations where token_hash = p_token_hash for update;
  if not found then raise exception 'INVITATION_INVALID'; end if;
  if inv.status = 'accepted' then raise exception 'INVITATION_ALREADY_ACCEPTED'; end if;
  if inv.status = 'revoked' then raise exception 'INVITATION_REVOKED'; end if;
  if inv.status = 'expired' or inv.expires_at <= now() then
    if inv.status = 'pending' then
      update salesperson_invitations set status = 'expired' where id = inv.id;
      perform audit_as(inv.business_id, null, 'system', 'invitation', inv.id, 'invitation_expired', jsonb_build_object('status', 'pending'), jsonb_build_object('status', 'expired'), null);
    end if;
    return jsonb_build_object('ok', false, 'code', 'INVITATION_EXPIRED');      -- returned (not raised) so the status change persists
  end if;
  select * into sp from salespersons where id = inv.salesperson_id and business_id = inv.business_id for update;
  if not found or not sp.active then raise exception 'SALESPERSON_INACTIVE'; end if;
  select lower(trim(email)) into u_email from auth.users where id = p_user;
  if u_email is null or u_email <> inv.email then raise exception 'EMAIL_MISMATCH'; end if;
  if exists (select 1 from profiles where user_id = p_user) then raise exception 'ACCOUNT_ALREADY_LINKED'; end if;
  if exists (select 1 from profiles where salesperson_id = sp.id) then raise exception 'ALREADY_HAS_ACCOUNT'; end if;
  insert into profiles(user_id, business_id, role, salesperson_id, active) values (p_user, inv.business_id, 'salesperson', sp.id, true);
  update salesperson_invitations set status = 'accepted', accepted_at = now(), accepted_user_id = p_user where id = inv.id;
  perform audit_as(inv.business_id, p_user, 'salesperson', 'invitation', inv.id, 'invitation_accepted',
    jsonb_build_object('status', 'pending'), jsonb_build_object('status', 'accepted', 'salesperson_id', sp.id), null);
  return jsonb_build_object('ok', true, 'salesperson_id', sp.id);
end $$;

-- =====================================================================================
-- 16. Assignments: assign, reassign, owner-return (all owner-only, locked, audited)
-- =====================================================================================
create or replace function assign_bills(p_salesperson uuid, p_bills uuid[], p_notes text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_id uuid; b uuid; v_bal numeric; v_ref text;
begin
  if p_bills is null or coalesce(array_length(p_bills, 1), 0) = 0 then raise exception 'NO_BILLS'; end if;
  if exists (select 1 from unnest(p_bills) x where x is null) then raise exception 'INVALID_BILL'; end if;
  if (select count(distinct x) from unnest(p_bills) x) <> array_length(p_bills, 1) then raise exception 'DUPLICATE_BILL_IN_REQUEST'; end if;
  perform 1 from salespersons where id = p_salesperson and business_id = v_biz and active for share;
  if not found then raise exception 'SALESPERSON_NOT_FOUND'; end if;
  perform 1 from bills where id = any(p_bills) and business_id = v_biz order by id for update;
  if (select count(*) from bills where id = any(p_bills) and business_id = v_biz) <> array_length(p_bills, 1) then raise exception 'BILL_NOT_FOUND'; end if;
  v_ref := 'A-' || to_char(now() at time zone 'Asia/Kolkata', 'YYMMDD') || '-' || substr(gen_random_uuid()::text, 1, 6);
  insert into collection_assignments(business_id, reference, salesperson_id, notes, created_by)
  values (v_biz, v_ref, p_salesperson, p_notes, auth.uid()) returning id into v_id;
  foreach b in array p_bills loop
    select balance into v_bal from bill_balances where bill_id = b and business_id = v_biz;
    if v_bal is null or v_bal <= 0 then raise exception 'BILL_NOT_ASSIGNABLE'; end if;
    if exists (select 1 from collection_assignment_items where bill_id = b and released_at is null) then raise exception 'ALREADY_ASSIGNED'; end if;
    insert into collection_assignment_items(assignment_id, bill_id, assigned_amount) values (v_id, b, v_bal);
  end loop;
  perform audit_event('assignment', v_id, 'assignment_created', null, jsonb_build_object('reference', v_ref, 'salesperson_id', p_salesperson, 'bills', p_bills));
  return v_id;
end $$;

create or replace function reassign_bill(p_bill uuid, p_salesperson uuid, p_reason text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_item uuid; v_old_sp uuid; v_old_asg uuid; v_bal numeric; v_id uuid; v_ref text;
begin
  if p_reason is null or length(trim(p_reason)) < 3 then raise exception 'REASON_REQUIRED'; end if;
  perform 1 from salespersons where id = p_salesperson and business_id = v_biz and active for share;
  if not found then raise exception 'SALESPERSON_NOT_FOUND'; end if;
  perform 1 from bills where id = p_bill and business_id = v_biz for update;
  if not found then raise exception 'BILL_NOT_FOUND'; end if;
  select balance into v_bal from bill_balances where bill_id = p_bill and business_id = v_biz;
  if v_bal is null or v_bal <= 0 then raise exception 'BILL_NOT_ASSIGNABLE'; end if;
  select i.id, a.salesperson_id, a.id into v_item, v_old_sp, v_old_asg from collection_assignment_items i
    join collection_assignments a on a.id = i.assignment_id where i.bill_id = p_bill and i.released_at is null and a.business_id = v_biz;
  if v_item is null then raise exception 'NOT_ASSIGNED'; end if;
  if v_old_sp = p_salesperson then raise exception 'SAME_SALESPERSON'; end if;
  perform _release_item(v_item, 'reassigned', auth.uid(), p_reason);
  v_ref := 'A-' || to_char(now() at time zone 'Asia/Kolkata', 'YYMMDD') || '-' || substr(gen_random_uuid()::text, 1, 6);
  insert into collection_assignments(business_id, reference, salesperson_id, notes, created_by)
  values (v_biz, v_ref, p_salesperson, 'Reassigned: ' || trim(p_reason), auth.uid()) returning id into v_id;
  insert into collection_assignment_items(assignment_id, bill_id, assigned_amount) values (v_id, p_bill, v_bal);
  perform audit_event('bill', p_bill, 'assignment_reassigned', jsonb_build_object('assignment_id', v_old_asg, 'salesperson_id', v_old_sp),
    jsonb_build_object('assignment_id', v_id, 'salesperson_id', p_salesperson), p_reason);
  return v_id;
end $$;

-- Owner-initiated release without reassignment (keeps the old name used by the UI).
create or replace function return_bill(p_bill uuid, p_reason text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_item uuid; v_sp uuid;
begin
  perform 1 from bills where id = p_bill and business_id = v_biz for update;
  if not found then raise exception 'BILL_NOT_FOUND'; end if;
  select i.id, a.salesperson_id into v_item, v_sp from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id
   where i.bill_id = p_bill and i.released_at is null and a.business_id = v_biz;
  if v_item is null then raise exception 'NOT_ASSIGNED'; end if;
  perform _release_item(v_item, 'returned', auth.uid(), p_reason);
  perform audit_event('bill', p_bill, 'assignment_released', jsonb_build_object('item', v_item, 'salesperson_id', v_sp), jsonb_build_object('release_reason', 'returned'), p_reason);
end $$;

-- =====================================================================================
-- 17. Collections
-- =====================================================================================
create or replace function _num(p text) returns numeric language plpgsql immutable set search_path = pg_catalog as $$
begin return p::numeric; exception when others then raise exception 'INVALID_AMOUNT'; end $$;
create or replace function _uuid(p text) returns uuid language plpgsql immutable set search_path = pg_catalog as $$
begin return p::uuid; exception when others then raise exception 'INVALID_BILL'; end $$;
create or replace function _sha(p text) returns text language sql immutable set search_path = pg_catalog as $$ select encode(sha256(convert_to(p, 'UTF8')), 'hex') $$;

-- OWNER entry (multi-bill). Payments are verified immediately: the owner is the verifier.
drop function if exists record_collection(jsonb, date, text, text, uuid, text, text, text);
create or replace function record_collection(p_items jsonb, p_date date, p_method text, p_reported_by text, p_assignment uuid,
  p_txn_ref text, p_notes text, p_idempotency_key text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); it jsonb; v_bill bills%rowtype; v_bal numeric; v_amt numeric; v_pid uuid; v_ids uuid[]; v_hash text;
        v_prev collection_requests%rowtype; v_sp uuid; n int := 0; v_pids uuid[] := '{}'; v_date date := coalesce(p_date, today_ist()); v_rc int;
begin
  if p_method is null or p_method not in ('cash','upi','bank_transfer','cheque','other') then raise exception 'INVALID_METHOD'; end if;
  if v_date > today_ist() then raise exception 'FUTURE_DATE'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 200 then raise exception 'NO_ITEMS'; end if;
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 100 then raise exception 'IDEMPOTENCY_KEY_REQUIRED'; end if;
  if length(coalesce(p_reported_by, '')) > 100 or length(coalesce(p_txn_ref, '')) > 100 or length(coalesce(p_notes, '')) > 500 then raise exception 'TEXT_TOO_LONG'; end if;
  if p_assignment is not null then
    select salesperson_id into v_sp from collection_assignments where id = p_assignment and business_id = v_biz;
    if not found then raise exception 'ASSIGNMENT_NOT_FOUND'; end if;
  end if;
  select _sha(coalesce(string_agg(_uuid(e->>'bill_id')::text || ':' || trim_scale(_money(_num(e->>'amount')))::text, ',' order by _uuid(e->>'bill_id')::text, _num(e->>'amount')), '')
         || '|' || v_date || '|' || p_method || '|' || coalesce(p_reported_by, '') || '|' || coalesce(p_assignment::text, '') || '|' || coalesce(p_txn_ref, '') || '|' || coalesce(p_notes, ''))
    into v_hash from jsonb_array_elements(p_items) e;
  insert into collection_requests(business_id, idempotency_key, request_hash) values (v_biz, p_idempotency_key, v_hash) on conflict do nothing;
  get diagnostics v_rc = row_count;
  if v_rc = 0 then
    select * into v_prev from collection_requests where business_id = v_biz and idempotency_key = p_idempotency_key;
    if v_prev.request_hash <> v_hash then raise exception 'IDEMPOTENCY_CONFLICT'; end if;
    return v_prev.result || jsonb_build_object('result', 'duplicate');
  end if;
  select array_agg(distinct _uuid(e->>'bill_id') order by _uuid(e->>'bill_id')) into v_ids from jsonb_array_elements(p_items) e;
  perform 1 from bills where id = any(v_ids) and business_id = v_biz order by id for update;
  if (select count(*) from bills where id = any(v_ids) and business_id = v_biz) <> array_length(v_ids, 1) then raise exception 'BILL_NOT_FOUND'; end if;
  for it in select * from jsonb_array_elements(p_items) loop
    v_amt := _money(_num(it->>'amount'));
    select * into v_bill from bills where id = _uuid(it->>'bill_id') and business_id = v_biz;
    select balance into v_bal from bill_balances where bill_id = v_bill.id and business_id = v_biz;
    if v_amt > v_bal then raise exception 'OVERPAYMENT: % has balance % but % was entered', v_bill.bill_number, v_bal, v_amt; end if;
    if v_date < v_bill.bill_date then raise exception 'DATE_BEFORE_BILL: %', v_bill.bill_number; end if;
    if p_assignment is not null and not exists (select 1 from collection_assignment_items where assignment_id = p_assignment and bill_id = v_bill.id) then
      raise exception 'BILL_NOT_IN_ASSIGNMENT: %', v_bill.bill_number; end if;
    insert into payments(business_id, bill_id, amount, payment_date, method, reported_by, assignment_id, salesperson_id, transaction_ref,
                         verification_status, notes, created_by)
    values (v_biz, v_bill.id, v_amt, v_date, p_method, nullif(trim(p_reported_by), ''), p_assignment, v_sp, nullif(trim(p_txn_ref), ''),
            'verified', nullif(trim(p_notes), ''), auth.uid()) returning id into v_pid;
    v_pids := v_pids || v_pid; n := n + 1;
    perform audit_event('payment', v_pid, 'recorded', null, jsonb_build_object('bill', v_bill.bill_number, 'amount', v_amt, 'method', p_method, 'entered_by', 'owner'));
    perform _settle_if_paid(v_bill.id, v_biz);
  end loop;
  update collection_requests set result = jsonb_build_object('result', 'recorded', 'count', n, 'payment_ids', to_jsonb(v_pids))
   where business_id = v_biz and idempotency_key = p_idempotency_key;
  return jsonb_build_object('result', 'recorded', 'count', n, 'payment_ids', to_jsonb(v_pids));
end $$;

-- SALESPERSON submission: ONE bill, derived identity, reserves balance, never touches the ledger.
create or replace function submit_collection(p_bill uuid, p_amount numeric, p_method text, p_date date, p_txn_ref text, p_notes text,
  p_idempotency_key text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_sp uuid := _need_sp(); v_biz uuid := current_sp_business_id(); v_date date := coalesce(p_date, today_ist()); v_hash text;
        v_prev collection_submissions%rowtype; b bills%rowtype; it record; v_bal numeric; v_res numeric; v_id uuid;
begin
  if p_bill is null then raise exception 'INVALID_BILL'; end if;
  perform _money(p_amount);
  if p_method is null or p_method not in ('cash','upi','bank_transfer','cheque','other') then raise exception 'INVALID_METHOD'; end if;
  if v_date > today_ist() then raise exception 'FUTURE_DATE'; end if;
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 100 then raise exception 'IDEMPOTENCY_KEY_REQUIRED'; end if;
  if length(coalesce(p_txn_ref, '')) > 100 or length(coalesce(p_notes, '')) > 500 then raise exception 'TEXT_TOO_LONG'; end if;
  v_hash := _sha(p_bill::text || '|' || trim_scale(p_amount)::text || '|' || p_method || '|' || v_date || '|' || coalesce(trim(p_txn_ref), '') || '|' || coalesce(trim(p_notes), ''));
  -- Idempotency first: a retry returns the ORIGINAL submission (never a new payment, never a silent zero).
  select * into v_prev from collection_submissions where salesperson_id = v_sp and idempotency_key = p_idempotency_key;
  if found then
    if v_prev.request_hash <> v_hash then raise exception 'IDEMPOTENCY_CONFLICT'; end if;
    return jsonb_build_object('result', 'duplicate', 'submission_id', v_prev.id, 'status', v_prev.status, 'amount', v_prev.amount);
  end if;
  perform 1 from salespersons where id = v_sp and active for share;           -- serialises with deactivation
  if not found then raise exception 'NOT_AUTHORIZED'; end if;
  select * into b from bills where id = p_bill and business_id = v_biz for update;
  if not found then raise exception 'NOT_ASSIGNED'; end if;
  select i.id as item_id, i.status as item_status, i.assignment_id, a.salesperson_id as asg_sp into it
    from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id
   where i.bill_id = b.id and i.released_at is null and a.business_id = v_biz;
  if not found or it.asg_sp <> v_sp then raise exception 'NOT_ASSIGNED'; end if;
  if it.item_status = 'pending_return' then raise exception 'RETURN_PENDING'; end if;
  if v_date < b.bill_date then raise exception 'DATE_BEFORE_BILL'; end if;
  select balance into v_bal from bill_balances where bill_id = b.id and business_id = v_biz;
  v_res := _reserved(b.id);
  if v_bal <= 0 then raise exception 'NO_BALANCE'; end if;
  if p_amount > v_bal - v_res then raise exception 'OVERPAYMENT: available % (balance %, pending %)', v_bal - v_res, v_bal, v_res; end if;
  begin
    insert into collection_submissions(business_id, bill_id, assignment_id, assignment_item_id, salesperson_id, amount, method, payment_date,
      transaction_ref, notes, idempotency_key, request_hash, submitted_by)
    values (v_biz, b.id, it.assignment_id, it.item_id, v_sp, p_amount, p_method, v_date, nullif(trim(p_txn_ref), ''), nullif(trim(p_notes), ''),
            p_idempotency_key, v_hash, auth.uid()) returning id into v_id;
  exception when unique_violation then
    select * into v_prev from collection_submissions where salesperson_id = v_sp and idempotency_key = p_idempotency_key;
    if found and v_prev.request_hash = v_hash then
      return jsonb_build_object('result', 'duplicate', 'submission_id', v_prev.id, 'status', v_prev.status, 'amount', v_prev.amount); end if;
    raise exception 'IDEMPOTENCY_CONFLICT';
  end;
  perform audit_event('collection_submission', v_id, 'collection_submitted', null,
    jsonb_build_object('bill', b.bill_number, 'amount', p_amount, 'method', p_method, 'payment_date', v_date, 'status', 'pending'));
  return jsonb_build_object('result', 'created', 'submission_id', v_id, 'status', 'pending', 'amount', p_amount);
end $$;

create or replace function verify_submission(p_submission uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_bill uuid; s collection_submissions%rowtype; v_bal numeric; v_pid uuid; v_name text; v_paid boolean; v_num text;
begin
  select bill_id into v_bill from collection_submissions where id = p_submission and business_id = v_biz;
  if not found then raise exception 'SUBMISSION_NOT_FOUND'; end if;
  perform 1 from bills where id = v_bill and business_id = v_biz for update;                       -- 1. lock bill
  select * into s from collection_submissions where id = p_submission and business_id = v_biz for update;   -- 2. lock submission
  if s.status = 'verified' then raise exception 'ALREADY_VERIFIED'; end if;
  if s.status <> 'pending' then raise exception 'NOT_PENDING'; end if;
  if exists (select 1 from payment_correction_requests where submission_id = s.id and status = 'pending') then raise exception 'CORRECTION_PENDING'; end if;
  if not exists (select 1 from collection_assignment_items where id = s.assignment_item_id and bill_id = s.bill_id and assignment_id = s.assignment_id) then
    raise exception 'ASSIGNMENT_MISMATCH'; end if;
  select balance into v_bal from bill_balances where bill_id = s.bill_id and business_id = v_biz;
  if s.amount > v_bal then raise exception 'OVERPAYMENT: balance % but submission is %', v_bal, s.amount; end if;
  select name into v_name from salespersons where id = s.salesperson_id;
  insert into payments(business_id, bill_id, amount, payment_date, method, reported_by, assignment_id, salesperson_id, transaction_ref,
                       verification_status, notes, created_by, submission_id)
  values (v_biz, s.bill_id, s.amount, s.payment_date, s.method, v_name, s.assignment_id, s.salesperson_id, s.transaction_ref,
          'verified', s.notes, auth.uid(), s.id) returning id into v_pid;
  update collection_submissions set status = 'verified', verified_by = auth.uid(), verified_at = now() where id = s.id;
  select bill_number into v_num from bills where id = s.bill_id;
  perform audit_event('collection_submission', s.id, 'collection_verified', jsonb_build_object('status', 'pending'),
    jsonb_build_object('status', 'verified', 'payment_id', v_pid, 'amount', s.amount, 'bill', v_num));
  v_paid := _settle_if_paid(s.bill_id, v_biz);
  return jsonb_build_object('result', 'verified', 'payment_id', v_pid, 'bill_paid', v_paid);
end $$;

create or replace function reject_submission(p_submission uuid, p_reason text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_bill uuid; s collection_submissions%rowtype;
begin
  if p_reason is null or length(trim(p_reason)) < 3 then raise exception 'REASON_REQUIRED'; end if;
  select bill_id into v_bill from collection_submissions where id = p_submission and business_id = v_biz;
  if not found then raise exception 'SUBMISSION_NOT_FOUND'; end if;
  perform 1 from bills where id = v_bill and business_id = v_biz for update;
  select * into s from collection_submissions where id = p_submission and business_id = v_biz for update;
  if s.status <> 'pending' then raise exception 'NOT_PENDING'; end if;
  update collection_submissions set status = 'rejected', rejected_by = auth.uid(), rejected_at = now(), rejection_reason = trim(p_reason) where id = s.id;
  update payment_correction_requests set status = 'rejected', decided_by = auth.uid(), decided_at = now(), decision_note = 'Submission rejected'
   where submission_id = s.id and status = 'pending';
  perform audit_event('collection_submission', s.id, 'collection_rejected', jsonb_build_object('status', 'pending'),
    jsonb_build_object('status', 'rejected', 'amount', s.amount), p_reason);
end $$;

-- =====================================================================================
-- 18. Corrections (only while the submission is still pending)
-- =====================================================================================
create or replace function request_correction(p_submission uuid, p_amount numeric, p_method text, p_date date, p_txn_ref text, p_notes text, p_reason text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_sp uuid := _need_sp(); v_biz uuid := current_sp_business_id(); v_bill uuid; s collection_submissions%rowtype; b bills%rowtype; v_id uuid;
begin
  if p_reason is null or length(trim(p_reason)) < 3 then raise exception 'REASON_REQUIRED'; end if;
  if p_amount is null and p_method is null and p_date is null and p_txn_ref is null and p_notes is null then raise exception 'NOTHING_TO_CORRECT'; end if;
  if p_amount is not null then perform _money(p_amount); end if;
  if p_method is not null and p_method not in ('cash','upi','bank_transfer','cheque','other') then raise exception 'INVALID_METHOD'; end if;
  if p_date is not null and p_date > today_ist() then raise exception 'FUTURE_DATE'; end if;
  if length(coalesce(p_txn_ref, '')) > 100 or length(coalesce(p_notes, '')) > 500 then raise exception 'TEXT_TOO_LONG'; end if;
  select bill_id into v_bill from collection_submissions where id = p_submission and business_id = v_biz and salesperson_id = v_sp;
  if not found then raise exception 'SUBMISSION_NOT_FOUND'; end if;
  perform 1 from salespersons where id = v_sp and active for share;
  if not found then raise exception 'NOT_AUTHORIZED'; end if;
  select * into b from bills where id = v_bill and business_id = v_biz for update;
  select * into s from collection_submissions where id = p_submission for update;
  if s.status = 'verified' then raise exception 'ALREADY_VERIFIED'; end if;
  if s.status <> 'pending' then raise exception 'NOT_PENDING'; end if;
  if p_date is not null and p_date < b.bill_date then raise exception 'DATE_BEFORE_BILL'; end if;
  begin
    insert into payment_correction_requests(business_id, submission_id, salesperson_id, original_amount, original_method, original_payment_date,
      original_transaction_ref, original_notes, requested_amount, requested_method, requested_payment_date, requested_transaction_ref, requested_notes,
      reason, requested_by)
    values (v_biz, s.id, v_sp, s.amount, s.method, s.payment_date, s.transaction_ref, s.notes, p_amount, p_method, p_date, nullif(trim(p_txn_ref), ''),
      nullif(trim(p_notes), ''), trim(p_reason), auth.uid()) returning id into v_id;
  exception when unique_violation then raise exception 'CORRECTION_ALREADY_PENDING';
  end;
  perform audit_event('payment_correction', v_id, 'correction_requested', null,
    jsonb_build_object('submission_id', s.id, 'amount', p_amount, 'method', p_method, 'payment_date', p_date), p_reason);
  return v_id;
end $$;

create or replace function decide_correction(p_request uuid, p_approve boolean, p_note text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); r payment_correction_requests%rowtype; s collection_submissions%rowtype; b bills%rowtype; v_bal numeric;
        n_amt numeric; n_method text; n_date date; n_ref text; n_notes text;
begin
  select * into r from payment_correction_requests where id = p_request and business_id = v_biz;
  if not found then raise exception 'REQUEST_NOT_FOUND'; end if;
  select * into b from bills where id = (select bill_id from collection_submissions where id = r.submission_id) for update;
  select * into s from collection_submissions where id = r.submission_id for update;
  select * into r from payment_correction_requests where id = p_request for update;
  if r.status <> 'pending' then raise exception 'NOT_PENDING'; end if;
  if s.status <> 'pending' then raise exception 'NOT_PENDING'; end if;
  if not p_approve then
    if p_note is null or length(trim(p_note)) < 3 then raise exception 'NOTE_REQUIRED'; end if;
    update payment_correction_requests set status = 'rejected', decided_by = auth.uid(), decided_at = now(), decision_note = trim(p_note) where id = r.id;
    perform audit_event('payment_correction', r.id, 'correction_rejected', jsonb_build_object('status', 'pending'), jsonb_build_object('status', 'rejected'), p_note);
    return;
  end if;
  n_amt := coalesce(r.requested_amount, s.amount); n_method := coalesce(r.requested_method, s.method); n_date := coalesce(r.requested_payment_date, s.payment_date);
  n_ref := coalesce(r.requested_transaction_ref, s.transaction_ref); n_notes := coalesce(r.requested_notes, s.notes);
  perform _money(n_amt);
  if n_date > today_ist() then raise exception 'FUTURE_DATE'; end if;
  if n_date < b.bill_date then raise exception 'DATE_BEFORE_BILL'; end if;
  if not exists (select 1 from collection_assignment_items where id = s.assignment_item_id and bill_id = s.bill_id) then raise exception 'ASSIGNMENT_MISMATCH'; end if;
  select balance into v_bal from bill_balances where bill_id = s.bill_id and business_id = v_biz;
  if n_amt > v_bal - _reserved(s.bill_id, s.id) then raise exception 'OVERPAYMENT: available %', v_bal - _reserved(s.bill_id, s.id); end if;
  update collection_submissions set amount = n_amt, method = n_method, payment_date = n_date, transaction_ref = n_ref, notes = n_notes, corrected_at = now() where id = s.id;
  update payment_correction_requests set status = 'approved', decided_by = auth.uid(), decided_at = now(), decision_note = nullif(trim(p_note), '') where id = r.id;
  -- Stays PENDING: approving a correction never verifies a payment.
  perform audit_event('collection_submission', s.id, 'correction_approved',
    jsonb_build_object('amount', s.amount, 'method', s.method, 'payment_date', s.payment_date, 'transaction_ref', s.transaction_ref, 'notes', s.notes),
    jsonb_build_object('amount', n_amt, 'method', n_method, 'payment_date', n_date, 'transaction_ref', n_ref, 'notes', n_notes, 'status', 'pending'), p_note);
end $$;

-- =====================================================================================
-- 19. Return requests
-- =====================================================================================
create or replace function request_return(p_bill uuid, p_reason text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_sp uuid := _need_sp(); v_biz uuid := current_sp_business_id(); it record; v_id uuid;
begin
  if p_reason is null or length(trim(p_reason)) < 3 then raise exception 'REASON_REQUIRED'; end if;
  perform 1 from salespersons where id = v_sp and active for share;
  if not found then raise exception 'NOT_AUTHORIZED'; end if;
  perform 1 from bills where id = p_bill and business_id = v_biz for update;
  if not found then raise exception 'NOT_ASSIGNED'; end if;
  select i.id as item_id, i.status as item_status, i.assignment_id, a.salesperson_id as asg_sp into it
    from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id
   where i.bill_id = p_bill and i.released_at is null and a.business_id = v_biz;
  if not found or it.asg_sp <> v_sp then raise exception 'NOT_ASSIGNED'; end if;
  if it.item_status <> 'active' then raise exception 'RETURN_PENDING'; end if;
  insert into return_requests(business_id, bill_id, assignment_id, assignment_item_id, salesperson_id, reason, requested_by)
  values (v_biz, p_bill, it.assignment_id, it.item_id, v_sp, trim(p_reason), auth.uid()) returning id into v_id;
  update collection_assignment_items set status = 'pending_return' where id = it.item_id;      -- blocks collection immediately
  perform audit_event('return_request', v_id, 'return_requested', jsonb_build_object('item_status', 'active'),
    jsonb_build_object('item_status', 'pending_return', 'bill_id', p_bill), p_reason);
  return v_id;
end $$;

create or replace function decide_return(p_request uuid, p_approve boolean, p_note text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); r return_requests%rowtype;
begin
  select * into r from return_requests where id = p_request and business_id = v_biz;
  if not found then raise exception 'REQUEST_NOT_FOUND'; end if;
  perform 1 from bills where id = r.bill_id and business_id = v_biz for update;
  select * into r from return_requests where id = p_request for update;
  if r.status <> 'pending' then raise exception 'NOT_PENDING'; end if;
  perform 1 from collection_assignment_items where id = r.assignment_item_id for update;
  if p_approve then
    update return_requests set status = 'approved', decided_by = auth.uid(), decided_at = now(), decision_note = nullif(trim(p_note), '') where id = r.id;
    perform _release_item(r.assignment_item_id, 'returned', auth.uid(), r.reason);
    perform audit_event('return_request', r.id, 'return_approved', jsonb_build_object('status', 'pending'), jsonb_build_object('status', 'approved', 'bill_released', true), p_note);
  else
    if p_note is null or length(trim(p_note)) < 3 then raise exception 'NOTE_REQUIRED'; end if;
    update return_requests set status = 'rejected', decided_by = auth.uid(), decided_at = now(), decision_note = trim(p_note) where id = r.id;
    update collection_assignment_items set status = 'active' where id = r.assignment_item_id and released_at is null;   -- collection reactivates
    perform audit_event('return_request', r.id, 'return_rejected', jsonb_build_object('status', 'pending'), jsonb_build_object('status', 'rejected', 'item_status', 'active'), p_note);
  end if;
end $$;

-- =====================================================================================
-- 20. Reversal (owner only) + reconciliation items for completed handovers
-- =====================================================================================
create or replace function reverse_payment(p_payment uuid, p_reason text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_bill uuid; p payments%rowtype; v_id uuid; was_paid boolean; v_n int;
begin
  if p_reason is null or length(trim(p_reason)) < 3 then raise exception 'REASON_REQUIRED'; end if;
  select bill_id into v_bill from payments where id = p_payment and business_id = v_biz and kind = 'payment';
  if not found then raise exception 'PAYMENT_NOT_FOUND'; end if;
  perform 1 from bills where id = v_bill and business_id = v_biz for update;
  select * into p from payments where id = p_payment and business_id = v_biz and kind = 'payment' for update;
  select is_archived into was_paid from bill_balances where bill_id = p.bill_id and business_id = v_biz;
  begin
    insert into payments(business_id, bill_id, kind, amount, payment_date, method, reverses_payment_id, reason, assignment_id, salesperson_id, created_by)
    values (v_biz, p.bill_id, 'reversal', p.amount, today_ist(), p.method, p.id, trim(p_reason), p.assignment_id, p.salesperson_id, auth.uid()) returning id into v_id;
  exception when unique_violation then raise exception 'ALREADY_REVERSED';
  end;
  perform audit_event('payment', v_id, 'payment_reversed', jsonb_build_object('payment_id', p.id, 'amount', p.amount, 'method', p.method),
    jsonb_build_object('reversal_id', v_id), p_reason);
  if was_paid then perform audit_event('bill', p.bill_id, 'restored_to_active', null, jsonb_build_object('reversal', v_id), p_reason); end if;
  -- Completed handovers that included this payment are NOT modified; the owner reconciles each one explicitly.
  insert into reconciliation_items(business_id, handover_id, payment_id, reversal_id, salesperson_id, method, channel, amount, created_by)
  select v_biz, h.id, p.id, v_id, p.salesperson_id, p.method, case when p.method = 'cash' then 'cash' else 'digital' end, p.amount, auth.uid()
    from cash_handovers h
   where h.business_id = v_biz and h.confirmed_at is not null and h.status in ('confirmed','disputed','resolved')
     and ((h.mode = 'assignment' and h.assignment_id is not null and h.assignment_id = p.assignment_id)
          or (h.mode = 'period' and p.salesperson_id is not null and h.salesperson_id = p.salesperson_id and p.payment_date between h.period_from and h.period_to))
     and coalesce((select s.submitted_at from collection_submissions s where s.id = p.submission_id), p.created_at) <= h.created_at;
  get diagnostics v_n = row_count;
  if v_n > 0 then perform audit_event('reconciliation', v_id, 'reconciliation_created', null, jsonb_build_object('items', v_n, 'payment_id', p.id, 'reversal_id', v_id), p_reason); end if;
  return v_id;
end $$;

-- =====================================================================================
-- 21. Handovers: snapshot of reported/verified/pending cash and digital; owner confirms; discrepancy -> disputed -> resolved
-- =====================================================================================
-- Scope totals. Cash and digital are never combined. Reversed payments are excluded; pending submissions are counted separately.
create or replace function _handover_scope(p_biz uuid, p_mode text, p_assignment uuid, p_sp uuid, p_from date, p_to date)
returns table (cash_verified numeric, cash_pending numeric, digital_verified numeric, digital_pending numeric)
language sql security definer set search_path = public, pg_temp as $$
  with pay as (
    select p.method, p.amount from payments p
     where p.business_id = p_biz and p.kind = 'payment'
       and not exists (select 1 from payments r where r.reverses_payment_id = p.id)
       and ((p_mode = 'assignment' and p.assignment_id = p_assignment)
         or (p_mode = 'period' and p.salesperson_id = p_sp and p.payment_date between p_from and p_to))),
  pen as (
    select s.method, s.amount from collection_submissions s
     where s.business_id = p_biz and s.status = 'pending'
       and ((p_mode = 'assignment' and s.assignment_id = p_assignment)
         or (p_mode = 'period' and s.salesperson_id = p_sp and s.payment_date between p_from and p_to)))
  select coalesce((select sum(amount) from pay where method = 'cash'), 0)::numeric(14,2),
         coalesce((select sum(amount) from pen where method = 'cash'), 0)::numeric(14,2),
         coalesce((select sum(amount) from pay where method <> 'cash'), 0)::numeric(14,2),
         coalesce((select sum(amount) from pen where method <> 'cash'), 0)::numeric(14,2) $$;

create or replace function handover_preview(p_mode text, p_assignment uuid, p_salesperson uuid, p_from date, p_to date) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_sp uuid := p_salesperson; r record;
begin
  if p_mode = 'assignment' then
    select salesperson_id into v_sp from collection_assignments where id = p_assignment and business_id = v_biz;
    if not found then raise exception 'ASSIGNMENT_NOT_FOUND'; end if;
  elsif p_mode = 'period' then
    if p_from is null or p_to is null or p_from > p_to then raise exception 'INVALID_PERIOD'; end if;
    if not exists (select 1 from salespersons where id = p_salesperson and business_id = v_biz) then raise exception 'SALESPERSON_NOT_FOUND'; end if;
  else raise exception 'INVALID_MODE'; end if;
  select * into r from _handover_scope(v_biz, p_mode, p_assignment, v_sp, p_from, p_to);
  return jsonb_build_object('salesperson_id', v_sp, 'cash_verified', r.cash_verified, 'cash_pending', r.cash_pending,
    'cash_expected', r.cash_verified + r.cash_pending, 'digital_verified', r.digital_verified, 'digital_pending', r.digital_pending,
    'digital_expected', r.digital_verified + r.digital_pending);
end $$;

drop function if exists record_handover(uuid, uuid, date, numeric, numeric, numeric, numeric, text);
create or replace function record_handover(p_mode text, p_assignment uuid, p_salesperson uuid, p_from date, p_to date, p_date date,
  p_reported_cash numeric, p_reported_digital numeric, p_notes text, p_status text default 'submitted') returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_sp uuid := p_salesperson; r record; v_id uuid; v_asg uuid := null;
begin
  if p_status not in ('draft','submitted') then raise exception 'INVALID_STATUS'; end if;
  perform _money(p_reported_cash, true); perform _money(p_reported_digital, true);
  if length(coalesce(p_notes, '')) > 500 then raise exception 'TEXT_TOO_LONG'; end if;
  if p_mode = 'assignment' then
    select salesperson_id into v_sp from collection_assignments where id = p_assignment and business_id = v_biz;
    if not found then raise exception 'ASSIGNMENT_NOT_FOUND'; end if;
    v_asg := p_assignment;
  elsif p_mode = 'period' then
    if p_from is null or p_to is null or p_from > p_to then raise exception 'INVALID_PERIOD'; end if;
    if not exists (select 1 from salespersons where id = p_salesperson and business_id = v_biz) then raise exception 'SALESPERSON_NOT_FOUND'; end if;
  else raise exception 'INVALID_MODE'; end if;
  select * into r from _handover_scope(v_biz, p_mode, v_asg, v_sp, p_from, p_to);
  insert into cash_handovers(business_id, assignment_id, salesperson_id, handover_date, mode, period_from, period_to, status,
    expected_amount, received_amount, digital_reported, digital_verified, cash_verified, cash_pending, cash_reported,
    digital_expected, digital_system_verified, digital_pending, notes, resolution_status, submitted_at, created_by)
  values (v_biz, v_asg, v_sp, coalesce(p_date, today_ist()), p_mode, p_from, p_to, p_status,
    r.cash_verified + r.cash_pending, 0, p_reported_digital, 0, r.cash_verified, r.cash_pending, p_reported_cash,
    r.digital_verified + r.digital_pending, r.digital_verified, r.digital_pending, nullif(trim(p_notes), ''), 'open',
    case when p_status = 'submitted' then now() end, auth.uid()) returning id into v_id;
  perform audit_event('handover', v_id, 'handover_submitted', null, jsonb_build_object('mode', p_mode, 'salesperson_id', v_sp, 'status', p_status,
    'expected_cash', r.cash_verified + r.cash_pending, 'reported_cash', p_reported_cash, 'expected_digital', r.digital_verified + r.digital_pending,
    'reported_digital', p_reported_digital));
  return v_id;
end $$;

-- draft -> submitted: re-snapshots the scope.
create or replace function submit_handover(p_handover uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); h cash_handovers%rowtype; r record;
begin
  select * into h from cash_handovers where id = p_handover and business_id = v_biz for update;
  if not found then raise exception 'HANDOVER_NOT_FOUND'; end if;
  if h.status <> 'draft' then raise exception 'INVALID_TRANSITION'; end if;
  select * into r from _handover_scope(v_biz, h.mode, h.assignment_id, h.salesperson_id, h.period_from, h.period_to);
  update cash_handovers set status = 'submitted', submitted_at = now(), expected_amount = r.cash_verified + r.cash_pending, cash_verified = r.cash_verified,
    cash_pending = r.cash_pending, digital_expected = r.digital_verified + r.digital_pending, digital_system_verified = r.digital_verified,
    digital_pending = r.digital_pending where id = h.id;
  perform audit_event('handover', h.id, 'handover_submitted', jsonb_build_object('status', 'draft'), jsonb_build_object('status', 'submitted'));
end $$;

-- submitted -> confirmed (no difference) | disputed (any difference, reason required). Confirm reported totals OR actual amounts.
create or replace function confirm_handover(p_handover uuid, p_use_reported boolean, p_cash numeric, p_digital numeric, p_reason text) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); h cash_handovers%rowtype; v_cash numeric; v_dig numeric; v_dc numeric; v_dd numeric; v_status text;
begin
  select * into h from cash_handovers where id = p_handover and business_id = v_biz for update;
  if not found then raise exception 'HANDOVER_NOT_FOUND'; end if;
  if h.status <> 'submitted' then raise exception 'INVALID_TRANSITION'; end if;
  if coalesce(p_use_reported, false) then v_cash := h.cash_reported; v_dig := h.digital_reported;
  else v_cash := _money(p_cash, true); v_dig := _money(p_digital, true); end if;
  v_dc := h.expected_amount - v_cash; v_dd := h.digital_expected - v_dig;
  v_status := case when v_dc = 0 and v_dd = 0 then 'confirmed' else 'disputed' end;
  if v_status = 'disputed' and (p_reason is null or length(trim(p_reason)) < 3) then raise exception 'DISCREPANCY_REASON_REQUIRED'; end if;
  update cash_handovers set received_amount = v_cash, digital_verified = v_dig, cash_discrepancy = v_dc, digital_discrepancy = v_dd,
    discrepancy_reason = nullif(trim(p_reason), ''), status = v_status, confirmed_by = auth.uid(), confirmed_at = now(),
    resolution_status = case when v_status = 'confirmed' then 'resolved' else 'open' end where id = h.id;
  perform audit_event('handover', h.id, 'handover_confirmed', jsonb_build_object('status', 'submitted'),
    jsonb_build_object('status', v_status, 'confirmed_cash', v_cash, 'confirmed_digital', v_dig, 'cash_discrepancy', v_dc, 'digital_discrepancy', v_dd), p_reason);
  if v_status = 'disputed' then
    perform audit_event('handover', h.id, 'handover_disputed', null, jsonb_build_object('cash_discrepancy', v_dc, 'digital_discrepancy', v_dd), p_reason);
  end if;
  return v_status;
end $$;

-- disputed -> resolved. Original amounts and the discrepancy stay on the row.
create or replace function resolve_handover(p_handover uuid, p_note text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); h cash_handovers%rowtype;
begin
  if p_note is null or length(trim(p_note)) < 3 then raise exception 'NOTE_REQUIRED'; end if;
  select * into h from cash_handovers where id = p_handover and business_id = v_biz for update;
  if not found then raise exception 'HANDOVER_NOT_FOUND'; end if;
  if h.status <> 'disputed' then raise exception 'INVALID_TRANSITION'; end if;
  update cash_handovers set status = 'resolved', resolution_status = 'resolved', resolution_note = trim(p_note), resolved_by = auth.uid(), resolved_at = now() where id = h.id;
  perform audit_event('handover', h.id, 'handover_resolved', jsonb_build_object('status', 'disputed'),
    jsonb_build_object('status', 'resolved', 'cash_discrepancy', h.cash_discrepancy, 'digital_discrepancy', h.digital_discrepancy), p_note);
end $$;

create or replace function resolve_reconciliation(p_item uuid, p_note text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); r reconciliation_items%rowtype;
begin
  if p_note is null or length(trim(p_note)) < 3 then raise exception 'NOTE_REQUIRED'; end if;
  select * into r from reconciliation_items where id = p_item and business_id = v_biz for update;
  if not found then raise exception 'ITEM_NOT_FOUND'; end if;
  if r.status <> 'open' then raise exception 'INVALID_TRANSITION'; end if;
  update reconciliation_items set status = 'resolved', resolution_note = trim(p_note), resolved_by = auth.uid(), resolved_at = now() where id = r.id;
  perform audit_event('reconciliation', r.id, 'reconciliation_resolved', jsonb_build_object('status', 'open'), jsonb_build_object('status', 'resolved'), p_note);
end $$;

-- =====================================================================================
-- 22. Salesperson read API (security definer; only safe columns; identity from the session, never from arguments)
-- =====================================================================================
create or replace function sp_me() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform _need_sp();
  return (select jsonb_build_object('salesperson_id', s.id, 'name', s.name, 'can_view_customer_balances', s.can_view_customer_balances) from salespersons s where s.id = current_sp_id());
end $$;

create or replace function sp_my_bills() returns table (bill_id uuid, bill_number text, amount numeric, verified_collected numeric, balance numeric,
  pending_mine numeric, pending_total numeric, available numeric, assignment_reference text, assignment_status text, return_pending boolean, payment_status text)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_sp uuid := _need_sp();
begin
  return query
  select b.id, b.bill_number, bb.amount, bb.collected, bb.balance,
    coalesce((select sum(s.amount) from collection_submissions s where s.bill_id = b.id and s.status = 'pending' and s.salesperson_id = v_sp), 0)::numeric(14,2),
    _reserved(b.id)::numeric(14,2), greatest(bb.balance - _reserved(b.id), 0)::numeric(14,2),
    a.reference, i.status, i.status = 'pending_return', bb.payment_status
  from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id
  join bills b on b.id = i.bill_id and b.business_id = a.business_id join bill_balances bb on bb.bill_id = b.id
  where a.salesperson_id = v_sp and a.business_id = current_sp_business_id() and i.released_at is null order by b.bill_number;
end $$;

create or replace function sp_my_submissions(p_limit int default 50, p_offset int default 0) returns table (id uuid, bill_number text, amount numeric, method text,
  payment_date date, transaction_ref text, notes text, status text, submitted_at timestamptz, rejection_reason text, verified_at timestamptz, correction_pending boolean, corrected boolean)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_sp uuid := _need_sp();
begin
  return query select s.id, b.bill_number, s.amount, s.method, s.payment_date, s.transaction_ref, s.notes, s.status, s.submitted_at, s.rejection_reason, s.verified_at,
    exists (select 1 from payment_correction_requests c where c.submission_id = s.id and c.status = 'pending'), s.corrected_at is not null
  from collection_submissions s join bills b on b.id = s.bill_id where s.salesperson_id = v_sp
  order by s.submitted_at desc limit least(greatest(p_limit, 1), 200) offset greatest(p_offset, 0);
end $$;

create or replace function sp_my_corrections() returns table (id uuid, submission_id uuid, bill_number text, original_amount numeric, requested_amount numeric,
  requested_method text, requested_payment_date date, reason text, status text, requested_at timestamptz, decision_note text)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_sp uuid := _need_sp();
begin
  return query select c.id, c.submission_id, b.bill_number, c.original_amount, c.requested_amount, c.requested_method, c.requested_payment_date, c.reason, c.status,
    c.requested_at, c.decision_note from payment_correction_requests c join collection_submissions s on s.id = c.submission_id join bills b on b.id = s.bill_id
  where c.salesperson_id = v_sp order by c.requested_at desc limit 100;
end $$;

create or replace function sp_my_returns() returns table (id uuid, bill_number text, reason text, status text, requested_at timestamptz, decided_at timestamptz, decision_note text)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_sp uuid := _need_sp();
begin
  return query select r.id, b.bill_number, r.reason, r.status, r.requested_at, r.decided_at, r.decision_note from return_requests r join bills b on b.id = r.bill_id
  where r.salesperson_id = v_sp order by r.requested_at desc limit 100;
end $$;

-- Own handovers only; drafts are the owner's working state and are not shown. Owner notes are not exposed.
create or replace function sp_my_handovers() returns table (id uuid, handover_date date, mode text, status text, expected_cash numeric, reported_cash numeric, confirmed_cash numeric,
  expected_digital numeric, reported_digital numeric, confirmed_digital numeric, cash_discrepancy numeric, digital_discrepancy numeric, discrepancy_reason text, confirmed_at timestamptz, resolved_at timestamptz)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_sp uuid := _need_sp();
begin
  return query select h.id, h.handover_date, h.mode, h.status, h.expected_amount, h.cash_reported,
    case when h.confirmed_at is null then null else h.received_amount end, h.digital_expected, h.digital_reported,
    case when h.confirmed_at is null then null else h.digital_verified end, h.cash_discrepancy, h.digital_discrepancy, h.discrepancy_reason, h.confirmed_at, h.resolved_at
  from cash_handovers h where h.salesperson_id = v_sp and h.business_id = current_sp_business_id() and h.status <> 'draft' order by h.created_at desc limit 100;
end $$;

create or replace function sp_dashboard() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_sp uuid := _need_sp(); v jsonb;
begin
  select jsonb_build_object(
    'assigned_bills', (select count(*) from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id where a.salesperson_id = v_sp and i.released_at is null),
    'assigned_outstanding', (select coalesce(sum(bb.balance), 0) from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id
                              join bill_balances bb on bb.bill_id = i.bill_id where a.salesperson_id = v_sp and i.released_at is null),
    'pending_amount', coalesce(sum(amount) filter (where status = 'pending'), 0),
    'verified_amount', coalesce(sum(amount) filter (where status = 'verified'), 0),
    'rejected_amount', coalesce(sum(amount) filter (where status = 'rejected'), 0),
    'reported_amount', coalesce(sum(amount) filter (where status in ('pending','verified')), 0),
    'pending_count', count(*) filter (where status = 'pending'),
    'pending_corrections', (select count(*) from payment_correction_requests where salesperson_id = v_sp and status = 'pending'),
    'pending_returns', (select count(*) from return_requests where salesperson_id = v_sp and status = 'pending'),
    'disputed_handovers', (select count(*) from cash_handovers where salesperson_id = v_sp and status = 'disputed'),
    'confirmed_handovers', (select count(*) from cash_handovers where salesperson_id = v_sp and status in ('confirmed','resolved'))
  ) into v from collection_submissions where salesperson_id = v_sp;
  return v;
end $$;

-- Customer-wide balances: only when the owner enabled it for THIS salesperson; read-only; name + bill numbers + amounts only.
-- Scope = customers that have at least one bill currently assigned to the caller. No contact details, notes or other salespeople's identities.
create or replace function sp_customer_balances() returns table (customer_name text, bill_number text, amount numeric, balance numeric, assigned_to_me boolean)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_sp uuid := _need_sp(); v_biz uuid := current_sp_business_id();
begin
  if not (select can_view_customer_balances from salespersons where id = v_sp) then raise exception 'NOT_ENABLED'; end if;
  return query
  select c.name, b.bill_number, bb.amount, bb.balance,
    exists (select 1 from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id
             where i.bill_id = b.id and i.released_at is null and a.salesperson_id = v_sp)
  from bills b join customers c on c.id = b.customer_id and c.business_id = b.business_id join bill_balances bb on bb.bill_id = b.id
  where b.business_id = v_biz and bb.balance > 0
    and b.customer_id in (select b2.customer_id from collection_assignment_items i2 join collection_assignments a2 on a2.id = i2.assignment_id
                           join bills b2 on b2.id = i2.bill_id where a2.salesperson_id = v_sp and i2.released_at is null and b2.customer_id is not null)
  order by c.name, b.bill_number;
end $$;

-- =====================================================================================
-- 23. Owner reporting
-- =====================================================================================
create or replace function owner_pending_counts() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner();
begin
  return jsonb_build_object(
    'submissions', (select count(*) from collection_submissions where business_id = v_biz and status = 'pending'),
    'corrections', (select count(*) from payment_correction_requests where business_id = v_biz and status = 'pending'),
    'returns', (select count(*) from return_requests where business_id = v_biz and status = 'pending'),
    'handovers_outstanding', (select count(*) from cash_handovers where business_id = v_biz and status in ('draft','submitted')),
    'handovers_disputed', (select count(*) from cash_handovers where business_id = v_biz and status = 'disputed'),
    'reconciliation_open', (select count(*) from reconciliation_items where business_id = v_biz and status = 'open'));
end $$;

create or replace function owner_salesperson_report(p_from date default null, p_to date default null, p_salesperson uuid default null)
returns table (salesperson_id uuid, name text, active boolean, active_assignments int, assigned_outstanding numeric, pending_returns int, pending_corrections int,
  reported_total numeric, verified_total numeric, pending_total numeric, rejected_total numeric,
  cash_verified numeric, cash_pending numeric, cash_reported numeric, cash_confirmed numeric, cash_held numeric,
  digital_verified numeric, digital_pending numeric, digital_reported numeric,
  handovers_outstanding int, handovers_disputed int, reconciliation_open int, returns_approved int, reassigned_away int)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner();
begin
  return query
  select s.id, s.name, s.active,
    (select count(*)::int from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id where a.salesperson_id = s.id and i.released_at is null),
    (select coalesce(sum(bb.balance), 0) from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id join bill_balances bb on bb.bill_id = i.bill_id
      where a.salesperson_id = s.id and i.released_at is null)::numeric,
    (select count(*)::int from return_requests r where r.salesperson_id = s.id and r.status = 'pending'),
    (select count(*)::int from payment_correction_requests c where c.salesperson_id = s.id and c.status = 'pending'),
    (v.vt + pe.pt)::numeric, v.vt::numeric, pe.pt::numeric, pe.rt::numeric,
    v.vc::numeric, pe.pc::numeric, (v.vc + pe.pc)::numeric, h.cc::numeric, (v.vc + pe.pc - h.cc)::numeric,
    v.vd::numeric, pe.pd::numeric, h.dr::numeric,
    (select count(*)::int from cash_handovers x where x.salesperson_id = s.id and x.status in ('draft','submitted')),
    (select count(*)::int from cash_handovers x where x.salesperson_id = s.id and x.status = 'disputed'),
    (select count(*)::int from reconciliation_items x where x.salesperson_id = s.id and x.status = 'open'),
    (select count(*)::int from return_requests r where r.salesperson_id = s.id and r.status = 'approved'),
    (select count(*)::int from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id where a.salesperson_id = s.id and i.release_reason = 'reassigned')
  from salespersons s
  cross join lateral (select coalesce(sum(p.amount), 0) as vt, coalesce(sum(p.amount) filter (where p.method = 'cash'), 0) as vc, coalesce(sum(p.amount) filter (where p.method <> 'cash'), 0) as vd
      from payments p where p.salesperson_id = s.id and p.kind = 'payment' and not exists (select 1 from payments r where r.reverses_payment_id = p.id)
       and (p_from is null or p.payment_date >= p_from) and (p_to is null or p.payment_date <= p_to)) v
  cross join lateral (select coalesce(sum(x.amount) filter (where x.status = 'pending'), 0) as pt, coalesce(sum(x.amount) filter (where x.status = 'rejected'), 0) as rt,
      coalesce(sum(x.amount) filter (where x.status = 'pending' and x.method = 'cash'), 0) as pc, coalesce(sum(x.amount) filter (where x.status = 'pending' and x.method <> 'cash'), 0) as pd
      from collection_submissions x where x.salesperson_id = s.id and (p_from is null or x.payment_date >= p_from) and (p_to is null or x.payment_date <= p_to)) pe
  cross join lateral (select coalesce(sum(y.received_amount) filter (where y.confirmed_at is not null), 0) as cc, coalesce(sum(y.digital_reported), 0) as dr
      from cash_handovers y where y.salesperson_id = s.id and (p_from is null or y.handover_date >= p_from) and (p_to is null or y.handover_date <= p_to)) h
  where s.business_id = v_biz and (p_salesperson is null or s.id = p_salesperson) order by s.name;
end $$;

-- =====================================================================================
-- 24. RLS + grants (explicit; fail closed)
-- =====================================================================================
do $$ declare t text; begin
  foreach t in array array['customers','collection_submissions','payment_correction_requests','return_requests','salesperson_invitations','reconciliation_items','collection_requests'] loop
    execute format('alter table %I enable row level security', t);
  end loop;
end $$;
-- Owners read their own business. Salespeople have NO direct table access to these; they use the sp_* functions.
create policy cust_sel on customers for select using (business_id = current_business_id());
create policy subm_sel on collection_submissions for select using (business_id = current_business_id());
create policy corr_sel on payment_correction_requests for select using (business_id = current_business_id());
create policy ret_sel on return_requests for select using (business_id = current_business_id());
create policy inv_sel on salesperson_invitations for select using (business_id = current_business_id());
create policy rec_sel on reconciliation_items for select using (business_id = current_business_id());
-- collection_requests: no policy and no grant => unreachable from clients.

revoke all on all tables in schema public from anon, authenticated;
grant select on business_profiles, profiles, salespersons, bills, bill_series, collection_assignments, collection_assignment_items,
  payments, cash_handovers, audit_logs, bill_balances, customers, collection_submissions, payment_correction_requests,
  return_requests, salesperson_invitations, reconciliation_items to authenticated;
-- Column-level tightening on the salesperson-visible tables is done by policy (owner-only) above; salespersons keeps sp_self_sel + owner policy.

-- Functions: nothing executable by default.
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function current_business_id(), current_sp_id(), current_sp_business_id() to authenticated;   -- needed by RLS policies
grant execute on function whoami(), bill_fmt(text,bigint,int) to authenticated;
grant execute on function
  create_bill(text,bigint,int,numeric,date,date,text), suggest_next_bill_number(text),
  create_customer(text,text,text,text,text), update_customer(uuid,text,text,text,text,text), set_bill_customer(uuid,uuid),
  create_salesperson(text), rename_salesperson(uuid,text), set_customer_visibility(uuid,boolean), deactivate_salesperson(uuid,text), reactivate_salesperson(uuid),
  create_invitation(uuid,text,text), revoke_invitation(uuid,text),
  assign_bills(uuid,uuid[],text), reassign_bill(uuid,uuid,text), return_bill(uuid,text),
  record_collection(jsonb,date,text,text,uuid,text,text,text), verify_submission(uuid), reject_submission(uuid,text),
  decide_correction(uuid,boolean,text), decide_return(uuid,boolean,text), reverse_payment(uuid,text),
  handover_preview(text,uuid,uuid,date,date), record_handover(text,uuid,uuid,date,date,date,numeric,numeric,text,text), submit_handover(uuid),
  confirm_handover(uuid,boolean,numeric,numeric,text), resolve_handover(uuid,text), resolve_reconciliation(uuid,text),
  owner_pending_counts(), owner_salesperson_report(date,date,uuid),
  submit_collection(uuid,numeric,text,date,text,text,text), request_correction(uuid,numeric,text,date,text,text,text), request_return(uuid,text),
  sp_me(), sp_my_bills(), sp_my_submissions(int,int), sp_my_corrections(), sp_my_returns(), sp_my_handovers(), sp_dashboard(), sp_customer_balances()
  to authenticated;
-- Server-only (service role) invitation steps. Never granted to anon/authenticated.
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function invitation_lookup(text), accept_invitation(text, uuid) to service_role;
  end if;
end $$;
-- Internal helpers (_need_owner, _need_sp, _money, _reserved, _release_item, _settle_if_paid, audit_as, audit_event, audit, today_ist...) stay
-- non-executable for clients; SECURITY DEFINER callers run them as the function owner.

-- =====================================================================================
-- 25. Server-only helper for the invitation page (service role): is there already an Auth user for this email, and does it
--     already have a profile? Lets the server finish a half-completed acceptance without ever touching an existing account.
-- =====================================================================================
create or replace function find_auth_user(p_email text) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select jsonb_build_object('id', u.id, 'has_profile', exists (select 1 from profiles p where p.user_id = u.id))
                   from auth.users u where lower(u.email) = lower(trim(p_email)) limit 1), 'null'::jsonb) $$;
revoke execute on function find_auth_user(text) from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then grant execute on function find_auth_user(text) to service_role; end if;
end $$;

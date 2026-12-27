-- 0004_p0_remediation.sql
-- P0 sprint after the independent audit of v4. Additive on top of 0001-0003 (never edit those).
--   F-01  lock-order inversion (salesperson row FOR UPDATE vs FK key-share locks taken by payment inserts)
--   F-02  salesperson reporting counted reversed payments as verified
--   F-03  handover confirmation ignored reversals made after the snapshot
--   F-06  invitation acceptance: exclusive claim + provenance-checked Auth users (no password reset of unknown accounts)

-- =====================================================================================
-- 1. F-01: lock strategy
-- Every INSERT into a child table (payments, submissions, assignments, reconciliation items ...) takes an implicit
-- FOR KEY SHARE lock on the parent row (salespersons / payments / cash_handovers). A FOR UPDATE on that parent conflicts with it,
-- which formed a cycle: verify_submission (bill lock -> key share on salesperson) vs deactivate_salesperson (salesperson FOR UPDATE -> bill lock).
-- FOR NO KEY UPDATE still serialises owner operations on the row (it conflicts with itself and with FOR SHARE) but is compatible with FOR KEY SHARE,
-- and these functions never change the key. Global order is now: salesperson (share / no key update) -> bill -> submission/payment -> handover.
-- =====================================================================================

create or replace function rename_salesperson(p_id uuid, p_name text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); o text;
begin
  if p_name is null or length(trim(p_name)) = 0 or length(p_name) > 200 then raise exception 'NAME_REQUIRED'; end if;
  select name into o from salespersons where id = p_id and business_id = v_biz for no key update;
  if not found then raise exception 'SALESPERSON_NOT_FOUND'; end if;
  update salespersons set name = trim(p_name) where id = p_id;
  perform audit_event('salesperson', p_id, 'salesperson_renamed', jsonb_build_object('name', o), jsonb_build_object('name', trim(p_name)));
end $$;

create or replace function set_customer_visibility(p_id uuid, p_enabled boolean) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); o boolean;
begin
  select can_view_customer_balances into o from salespersons where id = p_id and business_id = v_biz for no key update;
  if not found then raise exception 'SALESPERSON_NOT_FOUND'; end if;
  update salespersons set can_view_customer_balances = coalesce(p_enabled, false) where id = p_id;
  perform audit_event('salesperson', p_id, case when p_enabled then 'customer_visibility_enabled' else 'customer_visibility_disabled' end,
    jsonb_build_object('enabled', o), jsonb_build_object('enabled', coalesce(p_enabled, false)));
end $$;

create or replace function deactivate_salesperson(p_id uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); sp salespersons%rowtype; it record; v_released int := 0;
begin
  select * into sp from salespersons where id = p_id and business_id = v_biz for no key update;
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
  select * into sp from salespersons where id = p_id and business_id = v_biz for no key update;
  if not found then raise exception 'SALESPERSON_NOT_FOUND'; end if;
  if sp.active then raise exception 'ALREADY_ACTIVE'; end if;
  update salespersons set active = true, deactivated_at = null where id = p_id;
  update profiles set active = true where salesperson_id = p_id and business_id = v_biz;
  perform audit_event('salesperson', p_id, 'salesperson_activated', jsonb_build_object('active', false), jsonb_build_object('active', true));
end $$;

create or replace function create_invitation(p_salesperson uuid, p_email text, p_token_hash text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_email text := lower(trim(coalesce(p_email, ''))); sp salespersons%rowtype;
        v_old uuid; v_id uuid; v_exp timestamptz := now() + interval '7 days';
begin
  if v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' or length(v_email) > 254 then raise exception 'INVALID_EMAIL'; end if;
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then raise exception 'INVALID_TOKEN'; end if;
  select * into sp from salespersons where id = p_salesperson and business_id = v_biz for no key update;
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

create or replace function resolve_handover(p_handover uuid, p_note text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); h cash_handovers%rowtype;
begin
  if p_note is null or length(trim(p_note)) < 3 then raise exception 'NOTE_REQUIRED'; end if;
  select * into h from cash_handovers where id = p_handover and business_id = v_biz for no key update;
  if not found then raise exception 'HANDOVER_NOT_FOUND'; end if;
  if h.status <> 'disputed' then raise exception 'INVALID_TRANSITION'; end if;
  update cash_handovers set status = 'resolved', resolution_status = 'resolved', resolution_note = trim(p_note), resolved_by = auth.uid(), resolved_at = now() where id = h.id;
  perform audit_event('handover', h.id, 'handover_resolved', jsonb_build_object('status', 'disputed'),
    jsonb_build_object('status', 'resolved', 'cash_discrepancy', h.cash_discrepancy, 'digital_discrepancy', h.digital_discrepancy), p_note);
end $$;

-- =====================================================================================
-- 2. F-02: salesperson reporting nets out reversals
--    A submission is "reversed" when the payment it produced has a reversal row in the ledger.
-- =====================================================================================
create or replace function sp_dashboard() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_sp uuid := _need_sp(); v jsonb;
begin
  select jsonb_build_object(
    'assigned_bills', (select count(*) from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id where a.salesperson_id = v_sp and i.released_at is null),
    'assigned_outstanding', (select coalesce(sum(bb.balance), 0) from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id
                              join bill_balances bb on bb.bill_id = i.bill_id where a.salesperson_id = v_sp and i.released_at is null),
    'pending_amount', coalesce(sum(s.amount) filter (where s.status = 'pending'), 0),
    'verified_amount', coalesce(sum(s.amount) filter (where s.status = 'verified' and not s.reversed), 0),     -- net valid collections
    'reversed_amount', coalesce(sum(s.amount) filter (where s.status = 'verified' and s.reversed), 0),
    'rejected_amount', coalesce(sum(s.amount) filter (where s.status = 'rejected'), 0),
    'reported_amount', coalesce(sum(s.amount) filter (where s.status = 'pending' or (s.status = 'verified' and not s.reversed)), 0),
    'pending_count', count(*) filter (where s.status = 'pending'),
    'pending_corrections', (select count(*) from payment_correction_requests where salesperson_id = v_sp and status = 'pending'),
    'pending_returns', (select count(*) from return_requests where salesperson_id = v_sp and status = 'pending'),
    'disputed_handovers', (select count(*) from cash_handovers where salesperson_id = v_sp and status = 'disputed'),
    'confirmed_handovers', (select count(*) from cash_handovers where salesperson_id = v_sp and status in ('confirmed','resolved'))
  ) into v
  from (select cs.amount, cs.status,
               exists (select 1 from payments p join payments r on r.reverses_payment_id = p.id where p.submission_id = cs.id) as reversed
          from collection_submissions cs where cs.salesperson_id = v_sp) s;
  return v;
end $$;

drop function if exists sp_my_submissions(int, int);
create function sp_my_submissions(p_limit int default 50, p_offset int default 0) returns table (id uuid, bill_number text, amount numeric, method text,
  payment_date date, transaction_ref text, notes text, status text, submitted_at timestamptz, rejection_reason text, verified_at timestamptz,
  correction_pending boolean, corrected boolean, reversed boolean)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_sp uuid := _need_sp();
begin
  return query select s.id, b.bill_number, s.amount, s.method, s.payment_date, s.transaction_ref, s.notes, s.status, s.submitted_at, s.rejection_reason, s.verified_at,
    exists (select 1 from payment_correction_requests c where c.submission_id = s.id and c.status = 'pending'), s.corrected_at is not null,
    exists (select 1 from payments p join payments r on r.reverses_payment_id = p.id where p.submission_id = s.id)
  from collection_submissions s join bills b on b.id = s.bill_id where s.salesperson_id = v_sp
  order by s.submitted_at desc limit least(greatest(p_limit, 1), 200) offset greatest(p_offset, 0);
end $$;

-- =====================================================================================
-- 3. F-03: handover snapshots record exactly which payments / pending submissions they counted.
--    Confirmation recomputes against that membership, so a reversal made after the snapshot can never pass as zero-discrepancy cash.
-- =====================================================================================
create table handover_items (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references business_profiles(id),
  handover_id uuid not null references cash_handovers(id),
  kind text not null check (kind in ('verified','pending')),
  payment_id uuid references payments(id),
  submission_id uuid references collection_submissions(id),
  channel text not null check (channel in ('cash','digital')),
  amount numeric(14,2) not null check (amount > 0),
  created_at timestamptz not null default now(),
  check ((kind = 'verified' and payment_id is not null and submission_id is null) or (kind = 'pending' and submission_id is not null and payment_id is null)));
create unique index handover_items_pay_uk on handover_items (handover_id, payment_id) where payment_id is not null;
create unique index handover_items_sub_uk on handover_items (handover_id, submission_id) where submission_id is not null;
create index handover_items_pay_idx on handover_items (payment_id) where payment_id is not null;
create index handover_items_sub_idx on handover_items (submission_id) where submission_id is not null;
alter table handover_items enable row level security;
create policy hitems_sel on handover_items for select using (business_id = current_business_id());
revoke all on handover_items from anon, authenticated;
grant select on handover_items to authenticated;
create trigger handover_items_immutable before update on handover_items for each row execute function forbid_mutation();
create trigger handover_items_nodelete before delete on handover_items for each row execute function forbid_delete();

alter table cash_handovers add column if not exists cash_reversed numeric(14,2) not null default 0 check (cash_reversed >= 0);
alter table cash_handovers add column if not exists digital_reversed numeric(14,2) not null default 0 check (digital_reversed >= 0);
comment on column cash_handovers.cash_discrepancy is '(expected cash - cash reversed since snapshot) - confirmed cash; recorded at confirmation';

-- Items in scope right now. Reversed payments are excluded; pending submissions are separate rows.
create or replace function _handover_items(p_biz uuid, p_mode text, p_assignment uuid, p_sp uuid, p_from date, p_to date)
returns table (kind text, payment_id uuid, submission_id uuid, channel text, amount numeric)
language sql security definer set search_path = public, pg_temp as $$
  select 'verified'::text, p.id, null::uuid, case when p.method = 'cash' then 'cash' else 'digital' end, p.amount::numeric
    from payments p
   where p.business_id = p_biz and p.kind = 'payment'
     and not exists (select 1 from payments r where r.reverses_payment_id = p.id)
     and ((p_mode = 'assignment' and p.assignment_id = p_assignment)
       or (p_mode = 'period' and p.salesperson_id = p_sp and p.payment_date between p_from and p_to))
  union all
  select 'pending'::text, null::uuid, s.id, case when s.method = 'cash' then 'cash' else 'digital' end, s.amount::numeric
    from collection_submissions s
   where s.business_id = p_biz and s.status = 'pending'
     and ((p_mode = 'assignment' and s.assignment_id = p_assignment)
       or (p_mode = 'period' and s.salesperson_id = p_sp and s.payment_date between p_from and p_to)) $$;

create or replace function _handover_scope(p_biz uuid, p_mode text, p_assignment uuid, p_sp uuid, p_from date, p_to date)
returns table (cash_verified numeric, cash_pending numeric, digital_verified numeric, digital_pending numeric)
language sql security definer set search_path = public, pg_temp as $$
  select coalesce(sum(amount) filter (where channel = 'cash' and kind = 'verified'), 0)::numeric(14,2),
         coalesce(sum(amount) filter (where channel = 'cash' and kind = 'pending'), 0)::numeric(14,2),
         coalesce(sum(amount) filter (where channel = 'digital' and kind = 'verified'), 0)::numeric(14,2),
         coalesce(sum(amount) filter (where channel = 'digital' and kind = 'pending'), 0)::numeric(14,2)
    from _handover_items(p_biz, p_mode, p_assignment, p_sp, p_from, p_to) $$;

-- One read of the ledger -> one jsonb snapshot; totals and item rows are both derived from it (no drift between two reads).
create or replace function _handover_snapshot(p_biz uuid, p_mode text, p_assignment uuid, p_sp uuid, p_from date, p_to date) returns jsonb
language sql security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('kind', kind, 'payment_id', payment_id, 'submission_id', submission_id, 'channel', channel, 'amount', amount)), '[]'::jsonb)
    from _handover_items(p_biz, p_mode, p_assignment, p_sp, p_from, p_to) $$;

-- Snapshot items that have been reversed since (directly, or via the payment their pending submission became).
create or replace function _handover_reversed(p_handover uuid)
returns table (item_id uuid, payment_id uuid, reversal_id uuid, salesperson_id uuid, method text, channel text, amount numeric)
language sql stable security definer set search_path = public, pg_temp as $$
  select hi.id, p.id, r.id, p.salesperson_id, p.method, hi.channel, hi.amount
    from handover_items hi
    join payments p on p.kind = 'payment' and ((hi.kind = 'verified' and p.id = hi.payment_id) or (hi.kind = 'pending' and p.submission_id = hi.submission_id))
    join payments r on r.reverses_payment_id = p.id
   where hi.handover_id = p_handover $$;

create or replace function handover_check(p_handover uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); h cash_handovers%rowtype; c numeric; d numeric; n int;
begin
  select * into h from cash_handovers where id = p_handover and business_id = v_biz;
  if not found then raise exception 'HANDOVER_NOT_FOUND'; end if;
  select coalesce(sum(amount) filter (where channel = 'cash'), 0), coalesce(sum(amount) filter (where channel = 'digital'), 0), count(*) into c, d, n from _handover_reversed(h.id);
  return jsonb_build_object('reversed_count', n, 'cash_reversed', c, 'digital_reversed', d,
    'cash_expected_adjusted', h.expected_amount - c, 'digital_expected_adjusted', h.digital_expected - d);
end $$;

create or replace function record_handover(p_mode text, p_assignment uuid, p_salesperson uuid, p_from date, p_to date, p_date date,
  p_reported_cash numeric, p_reported_digital numeric, p_notes text, p_status text default 'submitted') returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_sp uuid := p_salesperson; v_id uuid; v_asg uuid := null; v_snap jsonb; cv numeric; cp numeric; dv numeric; dp numeric;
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
  v_snap := _handover_snapshot(v_biz, p_mode, v_asg, v_sp, p_from, p_to);
  select coalesce(sum(x.amount) filter (where x.channel = 'cash' and x.kind = 'verified'), 0), coalesce(sum(x.amount) filter (where x.channel = 'cash' and x.kind = 'pending'), 0),
         coalesce(sum(x.amount) filter (where x.channel = 'digital' and x.kind = 'verified'), 0), coalesce(sum(x.amount) filter (where x.channel = 'digital' and x.kind = 'pending'), 0)
    into cv, cp, dv, dp from jsonb_to_recordset(v_snap) as x(kind text, payment_id uuid, submission_id uuid, channel text, amount numeric);
  insert into cash_handovers(business_id, assignment_id, salesperson_id, handover_date, mode, period_from, period_to, status,
    expected_amount, received_amount, digital_reported, digital_verified, cash_verified, cash_pending, cash_reported,
    digital_expected, digital_system_verified, digital_pending, notes, resolution_status, submitted_at, created_by)
  values (v_biz, v_asg, v_sp, coalesce(p_date, today_ist()), p_mode, p_from, p_to, p_status,
    cv + cp, 0, p_reported_digital, 0, cv, cp, p_reported_cash, dv + dp, dv, dp, nullif(trim(p_notes), ''), 'open',
    case when p_status = 'submitted' then now() end, auth.uid()) returning id into v_id;
  if p_status = 'submitted' then   -- drafts get their membership when submitted (they re-snapshot)
    insert into handover_items(business_id, handover_id, kind, payment_id, submission_id, channel, amount)
    select v_biz, v_id, x.kind, x.payment_id, x.submission_id, x.channel, x.amount from jsonb_to_recordset(v_snap) as x(kind text, payment_id uuid, submission_id uuid, channel text, amount numeric);
  end if;
  perform audit_event('handover', v_id, 'handover_submitted', null, jsonb_build_object('mode', p_mode, 'salesperson_id', v_sp, 'status', p_status,
    'expected_cash', cv + cp, 'reported_cash', p_reported_cash, 'expected_digital', dv + dp, 'reported_digital', p_reported_digital));
  return v_id;
end $$;

create or replace function submit_handover(p_handover uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); h cash_handovers%rowtype; v_snap jsonb; cv numeric; cp numeric; dv numeric; dp numeric;
begin
  select * into h from cash_handovers where id = p_handover and business_id = v_biz for no key update;
  if not found then raise exception 'HANDOVER_NOT_FOUND'; end if;
  if h.status <> 'draft' then raise exception 'INVALID_TRANSITION'; end if;
  v_snap := _handover_snapshot(v_biz, h.mode, h.assignment_id, h.salesperson_id, h.period_from, h.period_to);
  select coalesce(sum(x.amount) filter (where x.channel = 'cash' and x.kind = 'verified'), 0), coalesce(sum(x.amount) filter (where x.channel = 'cash' and x.kind = 'pending'), 0),
         coalesce(sum(x.amount) filter (where x.channel = 'digital' and x.kind = 'verified'), 0), coalesce(sum(x.amount) filter (where x.channel = 'digital' and x.kind = 'pending'), 0)
    into cv, cp, dv, dp from jsonb_to_recordset(v_snap) as x(kind text, payment_id uuid, submission_id uuid, channel text, amount numeric);
  update cash_handovers set status = 'submitted', submitted_at = now(), expected_amount = cv + cp, cash_verified = cv, cash_pending = cp,
    digital_expected = dv + dp, digital_system_verified = dv, digital_pending = dp where id = h.id;
  insert into handover_items(business_id, handover_id, kind, payment_id, submission_id, channel, amount)
  select v_biz, h.id, x.kind, x.payment_id, x.submission_id, x.channel, x.amount from jsonb_to_recordset(v_snap) as x(kind text, payment_id uuid, submission_id uuid, channel text, amount numeric);
  perform audit_event('handover', h.id, 'handover_submitted', jsonb_build_object('status', 'draft'), jsonb_build_object('status', 'submitted'));
end $$;

-- submitted -> confirmed | disputed. Expected cash/digital are adjusted for snapshot items reversed since the snapshot; those items become
-- open reconciliation items. The stored snapshot (expected_*) is never altered; the adjustment is recorded in cash_reversed / digital_reversed.
create or replace function confirm_handover(p_handover uuid, p_use_reported boolean, p_cash numeric, p_digital numeric, p_reason text) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); h cash_handovers%rowtype; v_cash numeric; v_dig numeric; v_dc numeric; v_dd numeric; v_status text; v_rc numeric; v_rd numeric; v_n int;
begin
  select * into h from cash_handovers where id = p_handover and business_id = v_biz for no key update;   -- also serialises with reverse_payment
  if not found then raise exception 'HANDOVER_NOT_FOUND'; end if;
  if h.status <> 'submitted' then raise exception 'INVALID_TRANSITION'; end if;
  if coalesce(p_use_reported, false) then v_cash := h.cash_reported; v_dig := h.digital_reported;
  else v_cash := _money(p_cash, true); v_dig := _money(p_digital, true); end if;
  select coalesce(sum(amount) filter (where channel = 'cash'), 0), coalesce(sum(amount) filter (where channel = 'digital'), 0), count(*) into v_rc, v_rd, v_n from _handover_reversed(h.id);
  v_dc := (h.expected_amount - v_rc) - v_cash; v_dd := (h.digital_expected - v_rd) - v_dig;
  v_status := case when v_dc = 0 and v_dd = 0 then 'confirmed' else 'disputed' end;
  if v_status = 'disputed' and (p_reason is null or length(trim(p_reason)) < 3) then raise exception 'DISCREPANCY_REASON_REQUIRED'; end if;
  update cash_handovers set received_amount = v_cash, digital_verified = v_dig, cash_discrepancy = v_dc, digital_discrepancy = v_dd, cash_reversed = v_rc, digital_reversed = v_rd,
    discrepancy_reason = nullif(trim(p_reason), ''), status = v_status, confirmed_by = auth.uid(), confirmed_at = now(),
    resolution_status = case when v_status = 'confirmed' and v_n = 0 then 'resolved' else 'open' end where id = h.id;
  insert into reconciliation_items(business_id, handover_id, payment_id, reversal_id, salesperson_id, method, channel, amount, created_by)
  select v_biz, h.id, rv.payment_id, rv.reversal_id, rv.salesperson_id, rv.method, rv.channel, rv.amount, auth.uid() from _handover_reversed(h.id) rv
  on conflict (handover_id, reversal_id) do nothing;
  perform audit_event('handover', h.id, 'handover_confirmed', jsonb_build_object('status', 'submitted'),
    jsonb_build_object('status', v_status, 'confirmed_cash', v_cash, 'confirmed_digital', v_dig, 'cash_discrepancy', v_dc, 'digital_discrepancy', v_dd,
                       'cash_reversed', v_rc, 'digital_reversed', v_rd, 'reversed_items', v_n), p_reason);
  if v_n > 0 then perform audit_event('reconciliation', h.id, 'reconciliation_created', null, jsonb_build_object('items', v_n, 'handover_id', h.id, 'at', 'confirmation'), p_reason); end if;
  if v_status = 'disputed' then
    perform audit_event('handover', h.id, 'handover_disputed', null, jsonb_build_object('cash_discrepancy', v_dc, 'digital_discrepancy', v_dd), p_reason);
  end if;
  return v_status;
end $$;

-- Reversal: payment row is locked NO KEY UPDATE (serialises double reversal; compatible with FK key-share), the handovers whose snapshot
-- contains this payment are locked (same order as confirm_handover: handover rows only), then reconciliation items are created for the
-- ones already confirmed. Unconfirmed handovers are handled by confirm_handover itself.
create or replace function reverse_payment(p_payment uuid, p_reason text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_bill uuid; p payments%rowtype; v_id uuid; was_paid boolean; v_n int;
begin
  if p_reason is null or length(trim(p_reason)) < 3 then raise exception 'REASON_REQUIRED'; end if;
  select bill_id into v_bill from payments where id = p_payment and business_id = v_biz and kind = 'payment';
  if not found then raise exception 'PAYMENT_NOT_FOUND'; end if;
  perform 1 from bills where id = v_bill and business_id = v_biz for update;
  select * into p from payments where id = p_payment and business_id = v_biz and kind = 'payment' for no key update;
  select is_archived into was_paid from bill_balances where bill_id = p.bill_id and business_id = v_biz;
  perform 1 from cash_handovers h where h.business_id = v_biz
     and exists (select 1 from handover_items hi where hi.handover_id = h.id and (hi.payment_id = p.id or (p.submission_id is not null and hi.submission_id = p.submission_id)))
   order by h.id for no key update;
  begin
    insert into payments(business_id, bill_id, kind, amount, payment_date, method, reverses_payment_id, reason, assignment_id, salesperson_id, created_by)
    values (v_biz, p.bill_id, 'reversal', p.amount, today_ist(), p.method, p.id, trim(p_reason), p.assignment_id, p.salesperson_id, auth.uid()) returning id into v_id;
  exception when unique_violation then raise exception 'ALREADY_REVERSED';
  end;
  perform audit_event('payment', v_id, 'payment_reversed', jsonb_build_object('payment_id', p.id, 'amount', p.amount, 'method', p.method),
    jsonb_build_object('reversal_id', v_id), p_reason);
  if was_paid then perform audit_event('bill', p.bill_id, 'restored_to_active', null, jsonb_build_object('reversal', v_id), p_reason); end if;
  insert into reconciliation_items(business_id, handover_id, payment_id, reversal_id, salesperson_id, method, channel, amount, created_by)
  select v_biz, h.id, p.id, v_id, p.salesperson_id, p.method, case when p.method = 'cash' then 'cash' else 'digital' end, p.amount, auth.uid()
    from cash_handovers h
   where h.business_id = v_biz and h.confirmed_at is not null and h.status in ('confirmed','disputed','resolved')
     and exists (select 1 from handover_items hi where hi.handover_id = h.id and (hi.payment_id = p.id or (p.submission_id is not null and hi.submission_id = p.submission_id)))
  on conflict (handover_id, reversal_id) do nothing;
  get diagnostics v_n = row_count;
  if v_n > 0 then perform audit_event('reconciliation', v_id, 'reconciliation_created', null, jsonb_build_object('items', v_n, 'payment_id', p.id, 'reversal_id', v_id), p_reason); end if;
  return v_id;
end $$;

-- DEV DATA backfill: give already-recorded (non-draft) handovers a membership list, reconstructed from timestamps.
do $$ declare h record; begin
  for h in select * from cash_handovers where status <> 'draft' and not exists (select 1 from handover_items i where i.handover_id = cash_handovers.id) loop
    insert into handover_items(business_id, handover_id, kind, payment_id, channel, amount)
    select h.business_id, h.id, 'verified', p.id, case when p.method = 'cash' then 'cash' else 'digital' end, p.amount from payments p
     where p.business_id = h.business_id and p.kind = 'payment' and p.created_at <= h.created_at
       and not exists (select 1 from payments r where r.reverses_payment_id = p.id and r.created_at <= h.created_at)
       and (p.submission_id is null or exists (select 1 from collection_submissions s where s.id = p.submission_id and s.verified_at <= h.created_at))
       and ((h.mode = 'assignment' and p.assignment_id = h.assignment_id) or (h.mode = 'period' and p.salesperson_id = h.salesperson_id and p.payment_date between h.period_from and h.period_to));
    insert into handover_items(business_id, handover_id, kind, submission_id, channel, amount)
    select h.business_id, h.id, 'pending', s.id, case when s.method = 'cash' then 'cash' else 'digital' end, s.amount from collection_submissions s
     where s.business_id = h.business_id and s.submitted_at <= h.created_at and (s.status = 'pending' or s.verified_at > h.created_at or s.rejected_at > h.created_at)
       and ((h.mode = 'assignment' and s.assignment_id = h.assignment_id) or (h.mode = 'period' and s.salesperson_id = h.salesperson_id and s.payment_date between h.period_from and h.period_to));
  end loop;
end $$;

-- =====================================================================================
-- 4. F-06: invitation acceptance
--    * claim_invitation: exclusive, time-boxed claim (compare-and-set under the invitation row lock). Only the claim holder may finish.
--    * Auth users created by the invitation flow carry app_metadata.collection_invitation = <invitation id> (clients cannot set app_metadata).
--      accept_invitation refuses any Auth user without that provenance, so a pre-registered / unrelated account can never be linked,
--      and the server never resets the password of an account it did not create.
-- =====================================================================================
alter table salesperson_invitations add column if not exists claim_nonce uuid;
alter table salesperson_invitations add column if not exists claimed_at timestamptz;

create or replace function find_auth_user(p_email text) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select jsonb_build_object('id', u.id, 'has_profile', exists (select 1 from profiles p where p.user_id = u.id),
                          'created_by_invitation', u.raw_app_meta_data->>'collection_invitation', 'last_sign_in_at', u.last_sign_in_at)
                   from auth.users u where lower(u.email) = lower(trim(p_email)) limit 1), 'null'::jsonb) $$;

create or replace function claim_invitation(p_token_hash text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare inv salesperson_invitations%rowtype; sp salespersons%rowtype; v_nonce uuid := gen_random_uuid();
begin
  select * into inv from salesperson_invitations where token_hash = p_token_hash for update;
  if not found then return jsonb_build_object('ok', false, 'code', 'INVALID'); end if;
  if inv.status = 'accepted' then return jsonb_build_object('ok', false, 'code', 'ACCEPTED'); end if;
  if inv.status = 'revoked' then return jsonb_build_object('ok', false, 'code', 'REVOKED'); end if;
  if inv.status = 'expired' or inv.expires_at <= now() then
    if inv.status = 'pending' then
      update salesperson_invitations set status = 'expired' where id = inv.id;
      perform audit_as(inv.business_id, null, 'system', 'invitation', inv.id, 'invitation_expired', jsonb_build_object('status', 'pending'), jsonb_build_object('status', 'expired'), null);
    end if;
    return jsonb_build_object('ok', false, 'code', 'EXPIRED');
  end if;
  select * into sp from salespersons where id = inv.salesperson_id and business_id = inv.business_id;
  if not found or not sp.active then return jsonb_build_object('ok', false, 'code', 'SALESPERSON_INACTIVE'); end if;
  if inv.claimed_at is not null and inv.claimed_at > clock_timestamp() - interval '2 minutes' then
    return jsonb_build_object('ok', false, 'code', 'IN_PROGRESS');            -- another request holds a live claim
  end if;
  update salesperson_invitations set claim_nonce = v_nonce, claimed_at = clock_timestamp() where id = inv.id;
  return jsonb_build_object('ok', true, 'nonce', v_nonce, 'invitation_id', inv.id, 'email', inv.email);
end $$;

create or replace function release_claim(p_token_hash text, p_nonce uuid) returns void
language sql security definer set search_path = public, pg_temp as $$
  update salesperson_invitations set claim_nonce = null, claimed_at = null where token_hash = p_token_hash and claim_nonce = p_nonce and status = 'pending' $$;

drop function if exists accept_invitation(text, uuid);
create or replace function accept_invitation(p_token_hash text, p_user uuid, p_nonce uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare inv salesperson_invitations%rowtype; sp salespersons%rowtype; u_email text; u_meta text;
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
    return jsonb_build_object('ok', false, 'code', 'INVITATION_EXPIRED');
  end if;
  if p_nonce is null or inv.claim_nonce is distinct from p_nonce then raise exception 'CLAIM_LOST'; end if;        -- only the live claim holder may finish
  select * into sp from salespersons where id = inv.salesperson_id and business_id = inv.business_id for no key update;
  if not found or not sp.active then raise exception 'SALESPERSON_INACTIVE'; end if;
  select lower(trim(email)), raw_app_meta_data->>'collection_invitation' into u_email, u_meta from auth.users where id = p_user;
  if u_email is null or u_email <> inv.email then raise exception 'EMAIL_MISMATCH'; end if;
  if u_meta is distinct from inv.id::text then raise exception 'ACCOUNT_NOT_CREATED_BY_INVITATION'; end if;       -- provenance check
  if exists (select 1 from profiles where user_id = p_user) then raise exception 'ACCOUNT_ALREADY_LINKED'; end if;
  if exists (select 1 from profiles where salesperson_id = sp.id) then raise exception 'ALREADY_HAS_ACCOUNT'; end if;
  insert into profiles(user_id, business_id, role, salesperson_id, active) values (p_user, inv.business_id, 'salesperson', sp.id, true);
  update salesperson_invitations set status = 'accepted', accepted_at = now(), accepted_user_id = p_user, claim_nonce = null, claimed_at = null where id = inv.id;
  perform audit_as(inv.business_id, p_user, 'salesperson', 'invitation', inv.id, 'invitation_accepted',
    jsonb_build_object('status', 'pending'), jsonb_build_object('status', 'accepted', 'salesperson_id', sp.id), null);
  return jsonb_build_object('ok', true, 'salesperson_id', sp.id);
end $$;

-- =====================================================================================
-- 5. Grants for new / re-created functions (create-or-replace keeps existing ACLs; dropped+new functions need them) and a guard.
-- =====================================================================================
revoke execute on function _handover_items(uuid,text,uuid,uuid,date,date), _handover_snapshot(uuid,text,uuid,uuid,date,date), _handover_reversed(uuid),
  handover_check(uuid), sp_my_submissions(int,int), claim_invitation(text), release_claim(text,uuid), accept_invitation(text,uuid,uuid) from public, anon, authenticated;
grant execute on function handover_check(uuid), sp_my_submissions(int,int) to authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function claim_invitation(text), release_claim(text,uuid), accept_invitation(text,uuid,uuid) to service_role;
  end if;
end $$;
-- Fail the migration (and roll it back) if anything in public ended up callable by PUBLIC/anon.
do $$ declare bad text; begin
  select string_agg(p.proname, ', ') into bad from pg_proc p where p.pronamespace = 'public'::regnamespace
     and (has_function_privilege('public', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'));
  if bad is not null then raise exception 'FUNCTIONS EXECUTABLE BY PUBLIC/ANON: %', bad; end if;
end $$;

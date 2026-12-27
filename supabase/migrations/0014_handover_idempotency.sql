-- 0014: database-enforced idempotency for recording handovers. record_handover (0004) still does all the money work and
-- auditing; this wrapper makes sure one key can create at most one row. Keys are scoped to the business.
begin;
alter table public.cash_handovers add column idempotency_key uuid, add column request_hash text,
  add constraint cash_handovers_idem_chk check ((idempotency_key is null) = (request_hash is null));
create unique index cash_handovers_idem_uk on public.cash_handovers (business_id, idempotency_key) where idempotency_key is not null;

create function public.record_handover_once(p_key uuid, p_mode text, p_assignment uuid, p_salesperson uuid, p_from date, p_to date,
  p_date date, p_reported_cash numeric, p_reported_digital numeric, p_notes text, p_status text default 'submitted') returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_biz uuid := _need_owner(); v_hash text; v_id uuid; v_old text;
begin
  if p_key is null then raise exception 'IDEMPOTENCY_KEY_REQUIRED'; end if;
  -- numeric(14,2) so that 100, 100.0 and 100.00 are the same request; more decimals are rejected below, never rounded away.
  perform _money(p_reported_cash, true); perform _money(p_reported_digital, true);
  v_hash := md5(jsonb_build_array(p_mode, p_assignment, p_salesperson, p_from, p_to, p_date, p_reported_cash::numeric(14,2),
              p_reported_digital::numeric(14,2), nullif(trim(p_notes), ''), p_status)::text);
  -- A concurrent request with the same key waits here until the first commits or rolls back.
  perform pg_advisory_xact_lock(hashtextextended(v_biz::text || ':' || p_key::text, 0));
  select id, request_hash into v_id, v_old from cash_handovers where business_id = v_biz and idempotency_key = p_key;
  if found then
    if v_old is distinct from v_hash then raise exception 'HANDOVER_KEY_CONFLICT'; end if;
    return jsonb_build_object('result', 'duplicate', 'id', v_id);
  end if;
  v_id := record_handover(p_mode, p_assignment, p_salesperson, p_from, p_to, p_date, p_reported_cash, p_reported_digital, p_notes, p_status);
  update cash_handovers set idempotency_key = p_key, request_hash = v_hash where id = v_id;
  return jsonb_build_object('result', 'created', 'id', v_id);
end $$;
revoke all on function public.record_handover_once(uuid,text,uuid,uuid,date,date,date,numeric,numeric,text,text) from public, anon, authenticated, service_role;
grant execute on function public.record_handover_once(uuid,text,uuid,uuid,date,date,date,numeric,numeric,text,text) to authenticated;
commit;

-- 0005_audit_hardening.sql
-- Repository audit remediation. Additive on top of 0001-0004 (never edit those). Wrapped in one transaction: all or nothing.
--   A-02  lock-order inversion: accept_invitation took  invitation -> salesperson  while create_invitation (resend) and
--         deactivate_salesperson take  salesperson -> invitation.  Two transactions could deadlock; reproduced in
--         supabase/tests/concurrency_audit.sh (deadlock in every forced round before this migration).
--   A-03  salesperson_invitations.token_hash and claim_nonce were SELECT-able by the owner's browser-reachable role.
--         Neither is exploitable on its own (the functions that consume them are service_role only) but they are secret
--         material the owner UI never needs, so they are removed from the column grants (defence in depth).
--   A-04  TRUNCATE bypassed the row-level immutability triggers, and service_role held INSERT/UPDATE/DELETE/TRUNCATE on the
--         ledger tables. The ledger can now only be written by the SECURITY DEFINER functions.
begin;

-- =====================================================================================
-- A-02. accept_invitation: global lock order  salesperson -> invitation  (same as create_invitation / deactivate_salesperson).
-- The salesperson id is learnt with an UNLOCKED read of the invitation row (token_hash is unique; salesperson_id and business_id
-- are never updated). Everything is re-validated after both locks are held, so the unlocked read decides nothing by itself.
-- =====================================================================================
create or replace function accept_invitation(p_token_hash text, p_user uuid, p_nonce uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare inv salesperson_invitations%rowtype; sp salespersons%rowtype; u_email text; u_meta text;
        v_sp uuid; v_biz uuid; v_sp_found boolean;
begin
  select salesperson_id, business_id into v_sp, v_biz from salesperson_invitations where token_hash = p_token_hash;
  if not found then raise exception 'INVITATION_INVALID'; end if;

  select * into sp from salespersons where id = v_sp and business_id = v_biz for no key update;          -- 1. salesperson
  v_sp_found := found;
  select * into inv from salesperson_invitations where token_hash = p_token_hash for update;              -- 2. invitation
  if not found or inv.salesperson_id is distinct from v_sp or inv.business_id is distinct from v_biz then raise exception 'INVITATION_INVALID'; end if;

  if inv.status = 'accepted' then raise exception 'INVITATION_ALREADY_ACCEPTED'; end if;
  if inv.status = 'revoked' then raise exception 'INVITATION_REVOKED'; end if;
  if inv.status = 'expired' or inv.expires_at <= now() then
    if inv.status = 'pending' then
      update salesperson_invitations set status = 'expired' where id = inv.id;
      perform audit_as(inv.business_id, null, 'system', 'invitation', inv.id, 'invitation_expired', jsonb_build_object('status', 'pending'), jsonb_build_object('status', 'expired'), null);
    end if;
    return jsonb_build_object('ok', false, 'code', 'INVITATION_EXPIRED');
  end if;
  if p_nonce is null or inv.claim_nonce is distinct from p_nonce then raise exception 'CLAIM_LOST'; end if;   -- only the live claim holder may finish
  if not v_sp_found or not sp.active then raise exception 'SALESPERSON_INACTIVE'; end if;
  select lower(trim(email)), raw_app_meta_data->>'collection_invitation' into u_email, u_meta from auth.users where id = p_user;
  if u_email is null or u_email <> inv.email then raise exception 'EMAIL_MISMATCH'; end if;
  if u_meta is distinct from inv.id::text then raise exception 'ACCOUNT_NOT_CREATED_BY_INVITATION'; end if;   -- provenance check
  if exists (select 1 from profiles where user_id = p_user) then raise exception 'ACCOUNT_ALREADY_LINKED'; end if;
  if exists (select 1 from profiles where salesperson_id = sp.id) then raise exception 'ALREADY_HAS_ACCOUNT'; end if;
  insert into profiles(user_id, business_id, role, salesperson_id, active) values (p_user, inv.business_id, 'salesperson', sp.id, true);
  update salesperson_invitations set status = 'accepted', accepted_at = now(), accepted_user_id = p_user, claim_nonce = null, claimed_at = null where id = inv.id;
  perform audit_as(inv.business_id, p_user, 'salesperson', 'invitation', inv.id, 'invitation_accepted',
    jsonb_build_object('status', 'pending'), jsonb_build_object('status', 'accepted', 'salesperson_id', sp.id), null);
  return jsonb_build_object('ok', true, 'salesperson_id', sp.id);
end $$;
revoke all on function accept_invitation(text, uuid, uuid) from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then grant execute on function accept_invitation(text, uuid, uuid) to service_role; end if;
end $$;

-- =====================================================================================
-- A-03. Secret columns of salesperson_invitations are not readable through the API roles.
-- RLS still limits rows to the owner's business; the column list is an explicit allow-list (a new column is private by default).
-- =====================================================================================
revoke all on salesperson_invitations from anon;
revoke select on salesperson_invitations from authenticated;
grant select (id, business_id, salesperson_id, email, status, expires_at, created_at, created_by,
              accepted_at, accepted_user_id, revoked_at, revoked_by, revoke_reason) on salesperson_invitations to authenticated;

-- =====================================================================================
-- A-04. Ledger hardening.
--  * BEFORE TRUNCATE triggers (row-level triggers never fire for TRUNCATE).
--  * No API role may write the ledger tables directly; the SECURITY DEFINER functions (owner privileges) are the only writers.
-- =====================================================================================
create or replace function forbid_truncate() returns trigger language plpgsql set search_path = pg_catalog as $$
begin raise exception 'IMMUTABLE_RECORD: TRUNCATE on % is not allowed', tg_table_name using errcode = '42501'; end $$;
revoke all on function forbid_truncate() from public, anon, authenticated;

do $$ declare t text; begin
  foreach t in array array['payments', 'audit_logs', 'handover_items', 'collection_submissions'] loop
    execute format('drop trigger if exists %I on %I', t || '_no_truncate', t);
    execute format('create trigger %I before truncate on %I for each statement execute function forbid_truncate()', t || '_no_truncate', t);
    execute format('revoke truncate on %I from public, anon, authenticated', t);
    if exists (select 1 from pg_roles where rolname = 'service_role') then execute format('revoke truncate on %I from service_role', t); end if;
  end loop;
  foreach t in array array['payments', 'audit_logs', 'handover_items'] loop
    execute format('revoke insert, update, delete on %I from anon, authenticated', t);
    if exists (select 1 from pg_roles where rolname = 'service_role') then execute format('revoke insert, update, delete on %I from service_role', t); end if;
  end loop;
end $$;

-- Fail (and roll back) the whole migration if any of the hardening above did not take effect.
do $$ declare bad text; begin
  select string_agg(p.proname, ', ') into bad from pg_proc p where p.pronamespace = 'public'::regnamespace
     and (has_function_privilege('public', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'));
  if bad is not null then raise exception 'FUNCTIONS EXECUTABLE BY PUBLIC/ANON: %', bad; end if;
  if has_column_privilege('authenticated', 'salesperson_invitations', 'token_hash', 'select')
     or has_column_privilege('authenticated', 'salesperson_invitations', 'claim_nonce', 'select') then
    raise exception 'INVITATION SECRETS STILL READABLE BY authenticated';
  end if;
  if exists (select 1 from pg_roles where rolname = 'service_role') and
     (has_table_privilege('service_role', 'payments', 'insert') or has_table_privilege('service_role', 'payments', 'truncate')
      or has_table_privilege('service_role', 'audit_logs', 'update')) then
    raise exception 'service_role STILL HAS DIRECT WRITE ACCESS TO THE LEDGER';
  end if;
end $$;

commit;

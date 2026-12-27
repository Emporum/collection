-- Audit remediation (0005): invitation secret columns, ledger TRUNCATE/DML hardening, accept_invitation lock-order surface.
-- (The deadlock itself needs two sessions: see supabase/tests/concurrency_audit.sh.)

-- ---------------------------------------------------------------- A-03: invitation secrets
set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.ok((select count(*) from (select id, salesperson_id, email, status, expires_at, created_at from salesperson_invitations) x) > 0,
               'owner can still list invitations through the allow-listed columns');
  perform t.err('select token_hash from salesperson_invitations', 'permission denied', 'owner cannot read token_hash');
  perform t.err('select claim_nonce from salesperson_invitations', 'permission denied', 'owner cannot read claim_nonce');
  perform t.err('select * from salesperson_invitations', 'permission denied', 'select * on invitations is refused (secrets are not in the grant)');
  perform t.err('select id from salesperson_invitations where token_hash is not null', 'permission denied', 'secrets cannot be probed through a WHERE clause either');
  perform t.err('insert into salesperson_invitations(business_id, salesperson_id, email, token_hash, expires_at) values (gen_random_uuid(), gen_random_uuid(), ''x@x.test'', repeat(''a'',64), now())', 'permission denied', 'owner cannot insert invitations directly');
  perform t.err('update salesperson_invitations set status = ''accepted''', 'permission denied', 'owner cannot update invitations directly');
end $$;

select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.ok((select count(*) from salesperson_invitations) = 0, 'a salesperson sees no invitations (RLS)');
end $$;

reset role;
set role anon;
do $$ begin
  perform t.err('select id from salesperson_invitations', 'permission denied', 'anon cannot read invitations');
end $$;
reset role;

-- ---------------------------------------------------------------- A-04: ledger tables cannot be truncated or written directly
do $$ begin
  perform t.ok((select count(*) from payments) > 0, 'precondition: the ledger has rows');
  -- plain TRUNCATE of an FK-referenced table is refused by PostgreSQL itself; CASCADE is the form that used to wipe the ledger
  perform t.err('truncate payments cascade', 'IMMUTABLE_RECORD', 'TRUNCATE payments CASCADE is blocked even for a superuser/table owner');
  perform t.err('truncate audit_logs', 'IMMUTABLE_RECORD', 'TRUNCATE audit_logs is blocked');
  perform t.err('truncate handover_items', 'IMMUTABLE_RECORD', 'TRUNCATE handover_items is blocked');
  perform t.err('truncate handover_items cascade', 'IMMUTABLE_RECORD', 'TRUNCATE handover_items CASCADE is blocked');
  perform t.err('truncate collection_submissions cascade', 'IMMUTABLE_RECORD', 'TRUNCATE collection_submissions is blocked');
  perform t.err('truncate bills cascade', 'IMMUTABLE_RECORD', 'a CASCADE from bills cannot reach the ledger');
  perform t.err('update payments set amount = amount', 'IMMUTABLE_RECORD', 'UPDATE payments still blocked by the row trigger');
  perform t.err('delete from payments', 'IMMUTABLE_RECORD', 'DELETE payments still blocked by the row trigger');
  perform t.ok((select count(*) from payments) > 0, 'the ledger is intact after every attempt');
end $$;

do $$ declare r text; begin
  foreach r in array array['service_role', 'authenticated', 'anon'] loop
    perform t.ok(not has_table_privilege(r, 'payments', 'insert') and not has_table_privilege(r, 'payments', 'update')
             and not has_table_privilege(r, 'payments', 'delete') and not has_table_privilege(r, 'payments', 'truncate'),
             format('%s has no write/truncate privilege on payments', r));
    perform t.ok(not has_table_privilege(r, 'audit_logs', 'insert') and not has_table_privilege(r, 'audit_logs', 'update')
             and not has_table_privilege(r, 'audit_logs', 'delete') and not has_table_privilege(r, 'audit_logs', 'truncate'),
             format('%s has no write/truncate privilege on audit_logs', r));
    perform t.ok(not has_table_privilege(r, 'handover_items', 'insert') and not has_table_privilege(r, 'handover_items', 'truncate'),
             format('%s has no insert/truncate privilege on handover_items', r));
    perform t.ok(not has_table_privilege(r, 'collection_submissions', 'truncate'), format('%s cannot truncate collection_submissions', r));
  end loop;
end $$;

set role service_role;
do $$ begin
  perform t.err('truncate payments', 'permission denied', 'service_role cannot truncate payments');
  perform t.err('insert into payments(business_id) values (gen_random_uuid())', 'permission denied', 'service_role cannot insert into payments directly');
  perform t.err('delete from audit_logs', 'permission denied', 'service_role cannot delete audit rows');
end $$;
reset role;

-- ---------------------------------------------------------------- the writers still work: definer functions are unaffected
select t.claim('a1000000-0000-0000-0000-000000000001');
set role authenticated;
do $$ declare b uuid; v jsonb; begin
  b := (select bill_id from create_bill('AUD-', 7001, 0, 500, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1)));
  v := record_collection(jsonb_build_array(jsonb_build_object('bill_id', b, 'amount', '200')), null, 'cash', 'owner', null, null, null, 'audit-hardening-key-0001');
  perform t.ok(v->>'result' = 'recorded', 'record_collection still writes the ledger through the definer function');
  perform t.ok((select count(*) from payments where bill_id = b) = 1, 'exactly one payment row was written');
  perform reverse_payment((select id from payments where bill_id = b and kind = 'payment'), 'audit hardening check');
  perform t.ok((select count(*) from payments where bill_id = b) = 2, 'reverse_payment still appends the reversal row');
end $$;
reset role;

-- RLS / grants / privilege-escalation tests. Runs after 20_workflow (needs its data in business A).
update bills set notes = 'SECRET OWNER NOTE' where id = t.get('B1')::uuid;
create temp table _tbl(name text);
insert into _tbl values ('bills'),('payments'),('collection_assignments'),('collection_assignment_items'),('cash_handovers'),('audit_logs'),('business_profiles'),
  ('collection_submissions'),('payment_correction_requests'),('return_requests'),('salesperson_invitations'),('reconciliation_items'),('bill_series'),('bill_balances');
grant select on _tbl to authenticated, anon;

select t.put('PAY1', (select id::text from payments where submission_id = t.get('SUB1')::uuid));
select t.put('REC1', (select id::text from reconciliation_items limit 1));
-- ===== Owner A: sees only business A =====
set role authenticated; select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.ok((select count(*) from bills) > 0 and not exists (select 1 from bills where business_id <> 'a0000000-0000-0000-0000-000000000001'), 'owner A sees only business A bills');
  perform t.ok(not exists (select 1 from payments where business_id <> 'a0000000-0000-0000-0000-000000000001'), 'owner A sees no foreign payments');
  perform t.ok((select count(*) from audit_logs) > 0 and not exists (select 1 from audit_logs where business_id <> 'a0000000-0000-0000-0000-000000000001'), 'owner A sees only their own audit logs');
  perform t.ok((select count(*) from salespersons where business_id <> 'a0000000-0000-0000-0000-000000000001') = 0, 'owner A cannot see business B salespeople');
  perform t.err($q$insert into bills(business_id, bill_number, amount) values ('a0000000-0000-0000-0000-000000000001','HACK',1)$q$, 'permission denied', 'owner has no direct insert on bills (RPC only)');
  perform t.err($q$update profiles set role = 'salesperson' where user_id = auth.uid()$q$, 'permission denied', 'owner cannot update profiles directly');
  perform t.err($q$update payments set amount = 1$q$, 'permission denied', 'owner cannot update the ledger directly');
  perform t.err($q$delete from audit_logs$q$, 'permission denied', 'owner cannot delete audit logs');
  perform t.err($q$insert into collection_submissions(business_id) values ('a0000000-0000-0000-0000-000000000001')$q$, 'permission denied', 'no direct submissions insert');
end $$;

-- ===== Owner B: cross-business attempts using A's real ids =====
select t.claim('b1000000-0000-0000-0000-000000000001');
do $$ declare tb text; n bigint; begin
  for tb in select name from _tbl loop
    if tb = 'collection_assignment_items' then
      select count(*) into n from collection_assignment_items i join collection_assignments a on a.id = i.assignment_id where a.business_id = 'a0000000-0000-0000-0000-000000000001';
    else
      execute format('select count(*) from %I where %I = %L', tb, case when tb = 'business_profiles' then 'id' else 'business_id' end, 'a0000000-0000-0000-0000-000000000001') into n;
    end if;
    perform t.ok(n = 0, 'owner B reads no business-A rows from ' || tb);
  end loop;
  perform t.err(format('select verify_submission(%L)', t.get('SUB1')), 'SUBMISSION_NOT_FOUND', 'B cannot verify A''s collection');
  perform t.err(format('select reject_submission(%L, ''abcd'')', t.get('SUB1')), 'SUBMISSION_NOT_FOUND', 'B cannot reject A''s collection');
  perform t.err(format('select reassign_bill(%L, %L, ''abcd'')', t.get('B8'), 'b3000000-0000-0000-0000-000000000001'), 'BILL_NOT_FOUND', 'B cannot reassign A''s bill');
  perform t.err(format('select assign_bills(%L, array[%L::uuid], null)', 'b3000000-0000-0000-0000-000000000001', t.get('B6')), 'BILL_NOT_FOUND', 'B cannot assign A''s bill');
  perform t.err(format('select return_bill(%L, ''abcd'')', t.get('B8')), 'BILL_NOT_FOUND', 'B cannot return A''s bill');
  perform t.err(format('select record_collection(%L::jsonb, null, ''cash'', ''x'', null, null, null, ''xbiz-key-0001'')', jsonb_build_array(jsonb_build_object('bill_id', t.get('B6'), 'amount', '1'))), 'BILL_NOT_FOUND', 'B cannot record a payment on A''s bill');
  perform t.err(format('select reverse_payment(%L, ''abcd'')', t.get('PAY1')), 'PAYMENT_NOT_FOUND', 'B cannot reverse A''s payment');
  perform t.err(format('select decide_return(%L, true, null)', t.get('RQ1')), 'REQUEST_NOT_FOUND', 'B cannot decide A''s return request');
  perform t.err(format('select decide_correction(%L, true, null)', t.get('COR1')), 'REQUEST_NOT_FOUND', 'B cannot decide A''s correction');
  perform t.err(format('select resolve_handover(%L, ''abcd'')', t.get('H1')), 'HANDOVER_NOT_FOUND', 'B cannot resolve A''s handover');
  perform t.err(format('select confirm_handover(%L, true, null, null, null)', t.get('H1')), 'HANDOVER_NOT_FOUND', 'B cannot confirm A''s handover');
  perform t.err(format('select resolve_reconciliation(%L, ''abcd'')', t.get('REC1')), 'ITEM_NOT_FOUND', 'B cannot resolve A''s reconciliation');
  perform t.err(format('select deactivate_salesperson(%L, ''abcd'')', 'a3000000-0000-0000-0000-000000000001'), 'SALESPERSON_NOT_FOUND', 'B cannot deactivate A''s salesperson');
  perform t.err(format('select rename_salesperson(%L, ''abcd'')', 'a3000000-0000-0000-0000-000000000001'), 'SALESPERSON_NOT_FOUND', 'B cannot rename A''s salesperson');
  perform t.err(format('select handover_preview(''assignment'', %L, null, null, null)', t.get('ASG1')), 'ASSIGNMENT_NOT_FOUND', 'B cannot preview A''s assignment');
end $$;

-- ===== Salesperson S1: no direct table access beyond own profile / own salesperson row =====
select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ declare tb text; n bigint; begin
  for tb in select name from _tbl loop
    execute format('select count(*) from %I', tb) into n;
    perform t.ok(n = 0, 'salesperson S1 reads 0 rows directly from ' || tb);
  end loop;
  perform t.ok((select count(*) from profiles) = 1 and (select count(*) from salespersons) = 1 and (select id from salespersons) = 'a3000000-0000-0000-0000-000000000001', 'S1 sees only their own profile and salesperson record');
  -- writes
  perform t.err($q$insert into bills(business_id, bill_number, amount) values ('a0000000-0000-0000-0000-000000000001','HACK',1)$q$, 'permission denied', 'S1 cannot insert bills');
  perform t.err($q$update bills set amount = 1$q$, 'permission denied', 'S1 cannot edit bills');
  perform t.err($q$update payments set amount = 1$q$, 'permission denied', 'S1 cannot update payments');
  perform t.err($q$insert into payments(business_id, bill_id, amount, payment_date, method) values (gen_random_uuid(), gen_random_uuid(), 1, current_date, 'cash')$q$, 'permission denied', 'S1 cannot insert payments');
  perform t.err($q$delete from audit_logs$q$, 'permission denied', 'S1 cannot delete audit logs');
  perform t.err($q$update profiles set role = 'owner' where user_id = auth.uid()$q$, 'permission denied', 'S1 cannot promote themselves to owner');
  perform t.err($q$update profiles set business_id = 'b0000000-0000-0000-0000-000000000001' where user_id = auth.uid()$q$, 'permission denied', 'S1 cannot change business');
  perform t.err($q$update profiles set salesperson_id = 'a3000000-0000-0000-0000-000000000002' where user_id = auth.uid()$q$, 'permission denied', 'S1 cannot change salesperson identity');
  perform t.err($q$update profiles set active = true where user_id = auth.uid()$q$, 'permission denied', 'S1 cannot change profile active flag');
  perform t.err($q$insert into collection_submissions(business_id) values ('a0000000-0000-0000-0000-000000000001')$q$, 'permission denied', 'S1 cannot write submissions directly');
  perform t.err($q$update cash_handovers set status = 'resolved'$q$, 'permission denied', 'S1 cannot change handovers');
  perform t.err($q$update collection_assignment_items set released_at = now()$q$, 'permission denied', 'S1 cannot release assignments');
  -- owner-only functions
  perform t.err($q$select create_bill('X', 1, 0, 1, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1))$q$, 'NOT_AUTHORIZED', 'S1 cannot create bills');
  perform t.err(format('select assign_bills(%L, array[%L::uuid], null)', 'a3000000-0000-0000-0000-000000000001', t.get('B3')), 'NOT_AUTHORIZED', 'S1 cannot assign bills');
  perform t.err(format('select reassign_bill(%L, %L, ''abcd'')', t.get('B8'), 'a3000000-0000-0000-0000-000000000002'), 'NOT_AUTHORIZED', 'S1 cannot reassign bills');
  perform t.err(format('select return_bill(%L, ''abcd'')', t.get('B8')), 'NOT_AUTHORIZED', 'S1 cannot release bills directly');
  perform t.err(format('select record_collection(%L::jsonb, null, ''cash'', ''x'', null, null, null, ''s1-multi-0001'')', jsonb_build_array(jsonb_build_object('bill_id', t.get('B8'), 'amount', '1'))), 'NOT_AUTHORIZED', 'S1 cannot use the multi-bill owner collection function');
  perform t.err(format('select decide_return(%L, true, null)', t.get('RQ1')), 'NOT_AUTHORIZED', 'S1 cannot decide returns');
  perform t.err(format('select deactivate_salesperson(%L, ''abcd'')', 'a3000000-0000-0000-0000-000000000002'), 'NOT_AUTHORIZED', 'S1 cannot deactivate others');
  perform t.err(format('select deactivate_salesperson(%L, ''abcd'')', 'a3000000-0000-0000-0000-000000000001'), 'NOT_AUTHORIZED', 'S1 cannot deactivate themselves');
  perform t.err($q$select create_salesperson('x')$q$, 'NOT_AUTHORIZED', 'S1 cannot create salespeople');
  perform t.err($q$select owner_salesperson_report()$q$, 'NOT_AUTHORIZED', 'S1 cannot read owner reports');
  perform t.err($q$select owner_pending_counts()$q$, 'NOT_AUTHORIZED', 'S1 cannot read owner counters');
  perform t.err(format('select handover_preview(''assignment'', %L, null, null, null)', t.get('ASG1')), 'NOT_AUTHORIZED', 'S1 cannot preview handovers');
  -- internal helpers not executable
  perform t.err($q$select _need_owner()$q$, 'permission denied', 'internal helper _need_owner is not callable');
  perform t.err($q$select audit_event('x', gen_random_uuid(), 'forged', null, null, null)$q$, 'permission denied', 'audit_event is not callable by clients (no forged audit rows)');
  perform t.err($q$select audit_as(gen_random_uuid(), gen_random_uuid(), 'owner', 'x', gen_random_uuid(), 'forged', null, null, null)$q$, 'permission denied', 'audit_as is not callable by clients');
  perform t.err($q$select _release_item(gen_random_uuid(), 'paid', null)$q$, 'permission denied', 'internal _release_item not callable');
  perform t.err($q$select _settle_if_paid(gen_random_uuid(), gen_random_uuid())$q$, 'permission denied', '_settle_if_paid not callable');
  perform t.err($q$select today_ist()$q$, 'permission denied', 'internal today_ist not callable');
end $$;
-- own data only through the API
do $$ declare j text; begin
  perform t.ok(not exists (select 1 from sp_my_bills() where bill_number not in ('T-1','T-2','T-8','T-4')), 'sp_my_bills is limited to S1''s own assignments');
  select coalesce(string_agg(to_jsonb(x)::text, ' '), '') into j from (select * from sp_my_bills()) x;
  perform t.ok(position('SECRET OWNER NOTE' in j) = 0 and position('notes' in j) = 0, 'sp_my_bills never exposes bill notes');
  select coalesce(string_agg(to_jsonb(x)::text, ' '), '') into j from (select * from sp_my_submissions()) x;
  perform t.ok(not exists (select 1 from sp_my_submissions() where bill_number in ('T-3','T-5')), 'S1 collection history contains no other salesperson''s submissions');
  perform t.ok((select count(*) from sp_my_submissions()) = (select count(*) from sp_my_submissions(200, 0)), 'history is returned in full');
  perform t.ok((sp_dashboard()->>'verified_amount')::numeric = 1450 and (sp_dashboard()->>'pending_amount')::numeric = 350, 'dashboard verified is NET of reversals (1500 verified - 50 reversed = 1450) and pending is 350, kept apart');
  perform t.ok((sp_dashboard()->>'reversed_amount')::numeric = 50, 'the reversed 50 is reported separately, not as active verified money');
  perform t.ok((sp_dashboard()->>'rejected_amount')::numeric = 200, 'rejected amount reported separately');
end $$;

-- ===== a salesperson cannot collect another salesperson's bill =====
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare l1 uuid; l2 uuid; l3 uuid; begin
  select bill_id into l1 from create_bill('L-', 1, 0, 100, null, null, 'note L1', (select id from public.routes where business_id = current_business_id() order by id limit 1));
  select bill_id into l2 from create_bill('L-', 2, 0, 200, null, null, 'note L2', (select id from public.routes where business_id = current_business_id() order by id limit 1));
  select bill_id into l3 from create_bill('L-', 3, 0, 300, null, null, 'note L3', (select id from public.routes where business_id = current_business_id() order by id limit 1));
  perform assign_bills('a3000000-0000-0000-0000-000000000001', array[l1], null);
  perform assign_bills('a3000000-0000-0000-0000-000000000002', array[l2, l3], null);
  perform t.put('L1', l1::text); perform t.put('L2', l2::text);
end $$;
select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.err(format('select t.sub(%L, 10, ''cash'', ''key-l2-0001'')', t.get('L2')), 'NOT_ASSIGNED', 'S1 cannot collect a bill assigned to another salesperson');
end $$;
reset role;

-- ===== Another salesperson cannot touch S1's data by ID =====
set role authenticated; select t.claim('a2000000-0000-0000-0000-000000000002');
do $$ begin
  perform t.ok(not exists (select 1 from sp_my_submissions() where id = t.get('SUB1')::uuid), 'S2 cannot see S1''s submission');
  perform t.err(format('select request_correction(%L, 1, null, null, null, null, ''xyz'')', t.get('SUB1')), 'SUBMISSION_NOT_FOUND', 'S2 cannot request a correction by guessing S1''s submission id');
  perform t.err(format('select request_return(%L, ''xyz xyz'')', t.get('B8')), 'NOT_ASSIGNED', 'S2 cannot request return of S1''s bill');
  perform t.ok((select count(*) from sp_my_handovers()) = 0, 'S2 sees no handovers of S1');
end $$;
reset role;

-- ===== Anonymous and profile-less users =====
set role anon;
do $$ declare tb text; begin
  for tb in select name from _tbl loop
    perform t.err(format('select count(*) from %I', tb), 'permission denied', 'anon cannot read ' || tb);
  end loop;
  perform t.err($q$select whoami()$q$, 'permission denied', 'anon cannot call whoami');
  perform t.err($q$select * from sp_my_bills()$q$, 'permission denied', 'anon cannot call sp_my_bills');
  perform t.err($q$select submit_collection(gen_random_uuid(), 1, 'cash', null, null, null, 'anon-key-0001')$q$, 'permission denied', 'anon cannot submit');
  perform t.err($q$select verify_submission(gen_random_uuid())$q$, 'permission denied', 'anon cannot verify');
end $$;
reset role;
insert into auth.users(id, email) values ('d0000000-0000-0000-0000-000000000001', 'noprofile@x.test');
set role authenticated; select t.claim('d0000000-0000-0000-0000-000000000001');
do $$ declare tb text; n bigint; begin
  perform t.ok(whoami() is null, 'a user without a profile has no role (never defaults to owner)');
  for tb in select name from _tbl loop execute format('select count(*) from %I', tb) into n; perform t.ok(n = 0, 'profile-less user reads 0 rows from ' || tb); end loop;
  perform t.err($q$select create_bill('X', 1, 0, 1, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1))$q$, 'NOT_AUTHORIZED', 'profile-less user cannot create bills');
  perform t.err($q$select * from sp_my_bills()$q$, 'NOT_AUTHORIZED', 'profile-less user is not a salesperson');
end $$;
select t.claim(null);
do $$ begin perform t.err($q$select create_bill('X', 1, 0, 1, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1))$q$, 'NOT_AUTHORIZED', 'authenticated role with no JWT subject is rejected'); end $$;
reset role;

-- ===== Owner cannot use salesperson-only functions =====
set role authenticated; select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.err(format('select t.sub(%L, 1, ''cash'', ''owner-as-sp-001'')', t.get('B8')), 'NOT_AUTHORIZED', 'an owner cannot submit salesperson collections');
  perform t.err($q$select * from sp_my_bills()$q$, 'NOT_AUTHORIZED', 'owner has no salesperson dashboard');
end $$;
reset role;

-- ===== Database-level invariants (even for a superuser session) =====
do $$ begin
  perform t.err($q$update profiles set role = 'owner' where salesperson_id is not null$q$, 'PROFILE_IDENTITY_IMMUTABLE', 'profile role is frozen by trigger');
  perform t.err($q$update profiles set business_id = 'b0000000-0000-0000-0000-000000000001' where salesperson_id is not null$q$, 'PROFILE_IDENTITY_IMMUTABLE', 'profile business is frozen by trigger');
  perform t.err(format('insert into profiles(user_id, business_id, role, salesperson_id) values (%L, %L, ''salesperson'', %L)', 'd0000000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000001', (select id from salespersons where name = 'Bob NoAccount')), 'violates foreign key', 'salesperson profile cannot link a salesperson from another business (composite FK)');
  perform t.err($q$insert into profiles(user_id, business_id, role, salesperson_id) values ('d0000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-000000000001','owner','a3000000-0000-0000-0000-000000000001')$q$, 'profiles_role_sp_chk', 'owner profile cannot carry a salesperson id');
  perform t.err($q$insert into profiles(user_id, business_id, role) values ('d0000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-000000000001','salesperson')$q$, 'profiles_role_sp_chk', 'salesperson profile must carry a salesperson id');
  perform t.err($q$insert into profiles(user_id, business_id, role) values ('d0000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-000000000001','admin')$q$, 'profiles_role_chk', 'unknown role rejected');
  perform t.err($q$update payments set amount = amount + 1$q$, 'IMMUTABLE_RECORD', 'ledger rows cannot be updated, even by a superuser');
  perform t.err($q$delete from payments$q$, 'IMMUTABLE_RECORD', 'ledger rows cannot be deleted');
  perform t.err($q$update audit_logs set action = 'x'$q$, 'IMMUTABLE_RECORD', 'audit rows cannot be updated');
  perform t.err($q$delete from audit_logs$q$, 'IMMUTABLE_RECORD', 'audit rows cannot be deleted');
  perform t.err($q$delete from collection_submissions$q$, 'IMMUTABLE_RECORD', 'submissions cannot be deleted');
  perform t.err($q$delete from collection_assignment_items$q$, 'IMMUTABLE_RECORD', 'assignment history cannot be deleted');
  perform t.err($q$delete from cash_handovers$q$, 'IMMUTABLE_RECORD', 'handover history cannot be deleted');
end $$;

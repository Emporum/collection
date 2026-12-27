-- P0 regressions: F-02 (net reporting), F-03 (handover confirm vs reversals), F-06 (invitation claim / provenance), plus isolation of the new objects.
create sequence t.seq; grant usage on sequence t.seq to authenticated, service_role;
create function t.bill(amt numeric) returns uuid language sql as $$ select bill_id from create_bill('P0-', nextval('t.seq')::bigint, 0, amt, null, null, null, (select id from public.routes where business_id = current_business_id() order by id limit 1)) $$;
create function t.dash(k text) returns numeric language sql as $$ select (sp_dashboard()->>k)::numeric $$;
create function t.pay_of(sub uuid) returns uuid language sql as $$ select id from payments where submission_id = sub $$;
grant execute on all functions in schema t to authenticated, anon, service_role;
create function t.ledger_net(sp uuid) returns numeric language sql as
  $$ select coalesce(sum(case when kind = 'payment' then amount else -amount end), 0) from payments where salesperson_id = sp $$;
grant execute on function t.ledger_net(uuid) to authenticated;
create function t.setup_ho(chans text[], amts numeric[]) returns uuid language plpgsql as $$   -- assignment of bills, submissions by Rita verified; returns the assignment id
declare a uuid; bills uuid[] := '{}'; b uuid; i int; r jsonb; subs uuid[] := '{}';
begin
  for i in 1..array_length(amts, 1) loop b := t.bill(amts[i] + 1000); bills := bills || b; end loop;
  a := assign_bills('a3000000-0000-0000-0000-000000000f01', bills, 'handover scenario');
  perform t.claim('a2000000-0000-0000-0000-000000000f01');
  for i in 1..array_length(amts, 1) loop
    r := submit_collection(bills[i], amts[i], chans[i], null, null, null, 'ho-' || nextval('t.seq') || '-' || i || '-padpad'); subs := subs || (r->>'submission_id')::uuid;
  end loop;
  perform t.claim('a1000000-0000-0000-0000-000000000001');
  perform t.put('SUBS', array_to_string(subs, ','));
  return a;
end $$;
grant execute on function t.setup_ho(text[], numeric[]) to authenticated;
create function t.sub(n int) returns uuid language sql as $$ select (string_to_array(t.get('SUBS'), ','))[n]::uuid $$;
grant execute on function t.sub(int) to authenticated;
insert into auth.users(id, email) values ('a2000000-0000-0000-0000-000000000f01', 'rita@a.test');
insert into salespersons(id, business_id, name) values ('a3000000-0000-0000-0000-000000000f01', 'a0000000-0000-0000-0000-000000000001', 'Report Rita');
insert into profiles(user_id, business_id, role, salesperson_id) values ('a2000000-0000-0000-0000-000000000f01', 'a0000000-0000-0000-0000-000000000001', 'salesperson', 'a3000000-0000-0000-0000-000000000f01');

-- =========================== F-02: salesperson totals are NET of reversals ===========================
set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare b uuid; a uuid; i int; begin
  for i in 1..4 loop b := t.bill(1000); perform t.put('RB' || i, b::text); end loop;
  a := assign_bills('a3000000-0000-0000-0000-000000000f01', array[t.get('RB1')::uuid, t.get('RB2')::uuid, t.get('RB3')::uuid, t.get('RB4')::uuid], 'report test');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000f01');
do $$ declare r jsonb; begin
  r := submit_collection(t.get('RB1')::uuid, 100, 'cash', null, null, null, 'rita-key-0001'); perform t.put('RS1', r->>'submission_id');
  r := submit_collection(t.get('RB2')::uuid, 200, 'upi',  null, null, null, 'rita-key-0002'); perform t.put('RS2', r->>'submission_id');
  r := submit_collection(t.get('RB3')::uuid, 300, 'cash', null, null, null, 'rita-key-0003'); perform t.put('RS3', r->>'submission_id');
  r := submit_collection(t.get('RB4')::uuid, 400, 'cash', null, null, null, 'rita-key-0004'); perform t.put('RS4', r->>'submission_id');
end $$;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin perform verify_submission(t.get('RS1')::uuid); perform verify_submission(t.get('RS2')::uuid); perform verify_submission(t.get('RS3')::uuid); end $$;
do $$ declare rita uuid := 'a3000000-0000-0000-0000-000000000f01'; begin
  perform t.ok(t.ledger_net(rita) = 600, 'precondition: ledger net for Rita is 600');
  perform t.ok((select verified_total from owner_salesperson_report(null, null, rita)) = 600, 'owner report verified_total = 600');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000f01');
do $$ begin
  perform t.ok(t.dash('verified_amount') = 600 and t.dash('reversed_amount') = 0 and t.dash('pending_amount') = 400 and t.dash('reported_amount') = 1000, 'no reversals: verified 600, pending 400, reported 1000');
end $$;
-- partial reversal: one of three verified payments
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin perform reverse_payment(t.pay_of(t.get('RS1')::uuid), 'partial reversal test'); end $$;
do $$ declare rita uuid := 'a3000000-0000-0000-0000-000000000f01'; begin
  perform t.ok(t.ledger_net(rita) = 500 and (select verified_total from owner_salesperson_report(null, null, rita)) = 500, 'ledger and owner report agree: 500 after one reversal');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000f01');
do $$ begin
  perform t.ok(t.dash('verified_amount') = 500, 'F-02 partial reversal: dashboard verified = 500 (was 600 before the fix)');
  perform t.ok(t.dash('reversed_amount') = 100 and t.dash('reported_amount') = 900 and t.dash('pending_amount') = 400, 'reversed 100 shown separately; reported = 500 + 400 pending');
  perform t.ok((select reversed from sp_my_submissions() where id = t.get('RS1')::uuid) and not (select reversed from sp_my_submissions() where id = t.get('RS2')::uuid), 'history flags exactly the reversed submission');
  perform t.ok((select coalesce(sum(amount), 0) from sp_my_submissions() where status = 'verified' and not reversed) = t.dash('verified_amount'), 'history (verified and not reversed) sums to the dashboard figure');
  perform t.ok((select verified_collected from sp_my_bills() where bill_number = (select bill_number from sp_my_bills() limit 1) limit 1) is not null, 'per-bill verified (ledger based) still available');
end $$;
-- duplicate reversal must not change anything
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin perform t.err(format('select reverse_payment(%L, ''again please'')', t.pay_of(t.get('RS1')::uuid)), 'ALREADY_REVERSED', 'duplicate reversal rejected'); end $$;
-- multiple reversals
do $$ begin perform reverse_payment(t.pay_of(t.get('RS2')::uuid), 'second reversal'); end $$;
select t.claim('a2000000-0000-0000-0000-000000000f01');
do $$ begin perform t.ok(t.dash('verified_amount') = 300 and t.dash('reversed_amount') = 300 and t.dash('reported_amount') = 700, 'two reversals: verified 300, reversed 300, reported 700'); end $$;
-- complete reversal
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare rita uuid := 'a3000000-0000-0000-0000-000000000f01'; begin
  perform reverse_payment(t.pay_of(t.get('RS3')::uuid), 'third reversal');
  perform t.ok(t.ledger_net(rita) = 0 and (select verified_total from owner_salesperson_report(null, null, rita)) = 0, 'ledger and owner report agree: 0 after all reversed');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000f01');
do $$ begin
  perform t.ok(t.dash('verified_amount') = 0 and t.dash('reversed_amount') = 600 and t.dash('reported_amount') = 400 and t.dash('pending_amount') = 400, 'complete reversal: verified 0, reversed 600, only the 400 pending remains reported');
  perform t.ok((select count(*) from sp_my_submissions() where status = 'verified' and reversed) = 3, 'all three verified submissions flagged reversed in history');
end $$;
reset role;

-- =========================== F-03: handover confirmation vs reversals ===========================
set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare a uuid; h uuid; st text; today date := (now() at time zone 'Asia/Kolkata')::date; n int; hrow cash_handovers%rowtype; chk jsonb; begin
  -- A: reversal AFTER the snapshot, BEFORE confirmation; owner confirms the reported total. Must NOT be a clean zero-discrepancy confirmation.
  a := t.setup_ho(array['cash'], array[300]); perform verify_submission(t.sub(1));
  h := record_handover('assignment', a, null, null, null, null, 300, 0, null);
  perform t.ok((select count(*) from handover_items where handover_id = h and kind = 'verified' and amount = 300) = 1, 'A: snapshot membership recorded (1 verified cash item of 300)');
  perform reverse_payment(t.pay_of(t.sub(1)), 'cheque bounced');
  chk := handover_check(h); perform t.ok((chk->>'reversed_count')::int = 1 and (chk->>'cash_reversed')::numeric = 300 and (chk->>'cash_expected_adjusted')::numeric = 0, 'A: handover_check reports the reversal before confirmation');
  perform t.err(format('select confirm_handover(%L, true, null, null, null)', h), 'DISCREPANCY_REASON_REQUIRED', 'A: confirming 300 for a reversed 300 needs a reason (false zero-discrepancy prevented)');
  st := confirm_handover(h, true, null, null, 'reported cash was for the bounced cheque');
  select * into hrow from cash_handovers where id = h;
  perform t.ok(st = 'disputed' and hrow.cash_discrepancy = -300 and hrow.cash_reversed = 300, 'A: disputed, discrepancy -300 (received 300 against an adjusted expectation of 0), cash_reversed 300');
  perform t.ok(hrow.expected_amount = 300 and hrow.cash_reported = 300 and hrow.received_amount = 300, 'A: historical snapshot (expected 300) and reported/received preserved');
  perform t.ok((select count(*) from reconciliation_items where handover_id = h and status = 'open' and channel = 'cash' and amount = 300) = 1, 'A: one open reconciliation item for the reversed payment');
  -- B: reversal before confirmation; owner confirms what was ACTUALLY received (0) -> legitimately confirmed, but still flagged for reconciliation
  a := t.setup_ho(array['cash'], array[300]); perform verify_submission(t.sub(1));
  h := record_handover('assignment', a, null, null, null, null, 300, 0, null);
  perform reverse_payment(t.pay_of(t.sub(1)), 'reversed before confirmation');
  st := confirm_handover(h, false, 0, 0, null);
  select * into hrow from cash_handovers where id = h;
  perform t.ok(st = 'confirmed' and hrow.cash_discrepancy = 0 and hrow.resolution_status = 'open', 'B: actual 0 received after the reversal confirms, but resolution stays open');
  perform t.ok((select count(*) from reconciliation_items where handover_id = h and status = 'open') = 1, 'B: reconciliation item still created');
  -- C: multiple reversals, mixed channels, plus a pending item
  a := t.setup_ho(array['cash','upi','cash','cash'], array[100, 200, 300, 50]);
  perform verify_submission(t.sub(1)); perform verify_submission(t.sub(2)); perform verify_submission(t.sub(3));      -- 4th stays pending
  h := record_handover('assignment', a, null, null, null, null, 450, 200, null);
  perform t.ok((select expected_amount = 450 and digital_expected = 200 and cash_pending = 50 from cash_handovers where id = h), 'C: snapshot expected cash 450 (incl. 50 pending), digital 200');
  perform reverse_payment(t.pay_of(t.sub(1)), 'c1 reversal'); perform reverse_payment(t.pay_of(t.sub(2)), 'c2 reversal');
  chk := handover_check(h); perform t.ok((chk->>'reversed_count')::int = 2 and (chk->>'cash_reversed')::numeric = 100 and (chk->>'digital_reversed')::numeric = 200, 'C: two reversals counted per channel (cash 100, digital 200)');
  perform t.err(format('select confirm_handover(%L, false, 450, 200, null)', h), 'DISCREPANCY_REASON_REQUIRED', 'C: confirming the stale totals is refused without a reason');
  st := confirm_handover(h, false, 350, 0, null);
  select * into hrow from cash_handovers where id = h;
  perform t.ok(st = 'confirmed' and hrow.cash_discrepancy = 0 and hrow.digital_discrepancy = 0 and hrow.cash_reversed = 100 and hrow.digital_reversed = 200, 'C: actual 350 cash / 0 digital reconciles exactly after two reversals');
  perform t.ok((select count(*) from reconciliation_items where handover_id = h) = 2 and (select count(*) from reconciliation_items where handover_id = h and channel = 'digital' and amount = 200) = 1, 'C: two reconciliation items (cash 100, digital 200)');
  -- D: reversal AFTER confirmation (two payments) -> items, handover untouched
  a := t.setup_ho(array['cash','cash'], array[100, 200]); perform verify_submission(t.sub(1)); perform verify_submission(t.sub(2));
  h := record_handover('assignment', a, null, null, null, null, 300, 0, null);
  st := confirm_handover(h, true, null, null, null); perform t.ok(st = 'confirmed', 'D: clean confirmation before any reversal');
  select * into hrow from cash_handovers where id = h; 
  perform reverse_payment(t.pay_of(t.sub(1)), 'd1 reversal'); perform reverse_payment(t.pay_of(t.sub(2)), 'd2 reversal');
  perform t.ok((select count(*) from reconciliation_items where handover_id = h and status = 'open') = 2, 'D: both late reversals produced open reconciliation items');
  perform t.ok((select to_jsonb(x) from cash_handovers x where id = h) = to_jsonb(hrow), 'D: the confirmed handover row is byte-for-byte unchanged');
  -- E: pending at snapshot, verified, then reversed, before confirmation (membership via submission)
  a := t.setup_ho(array['cash'], array[400]);
  h := record_handover('assignment', a, null, null, null, null, 400, 0, null);
  perform t.ok((select kind = 'pending' from handover_items where handover_id = h), 'E: snapshot item is the pending submission');
  perform verify_submission(t.sub(1)); perform reverse_payment(t.pay_of(t.sub(1)), 'e1 reversal');
  chk := handover_check(h); perform t.ok((chk->>'cash_reversed')::numeric = 400, 'E: reversal of the payment a pending item became is found');
  st := confirm_handover(h, true, null, null, 'pending cash then reversed');
  perform t.ok(st = 'disputed' and (select cash_reversed = 400 and cash_discrepancy = -400 from cash_handovers where id = h), 'E: disputed with the reversal accounted for');
  -- F: reversal BEFORE the snapshot is simply excluded (no double adjustment)
  a := t.setup_ho(array['cash','cash'], array[100, 200]); perform verify_submission(t.sub(1)); perform verify_submission(t.sub(2));
  perform reverse_payment(t.pay_of(t.sub(1)), 'f1 reversal');
  h := record_handover('assignment', a, null, null, null, null, 200, 0, null);
  perform t.ok((select expected_amount = 200 from cash_handovers where id = h), 'F: reversal before the snapshot is excluded from expected (200)');
  st := confirm_handover(h, true, null, null, null);
  perform t.ok(st = 'confirmed' and (select cash_reversed = 0 and cash_discrepancy = 0 from cash_handovers where id = h) and not exists (select 1 from reconciliation_items where handover_id = h), 'F: clean confirmation, no adjustment, no items');
  -- G: draft handover gets its membership at submit time
  a := t.setup_ho(array['cash'], array[100]); perform verify_submission(t.sub(1));
  h := record_handover('assignment', a, null, null, null, null, 100, 0, null, 'draft');
  perform t.ok(not exists (select 1 from handover_items where handover_id = h), 'G: a draft has no membership yet');
  perform submit_handover(h);
  perform t.ok((select count(*) from handover_items where handover_id = h) = 1, 'G: membership created at submit');
  perform reverse_payment(t.pay_of(t.sub(1)), 'g1 reversal');
  perform t.ok(not exists (select 1 from reconciliation_items where handover_id = h), 'G: unconfirmed handovers get items only at confirmation');
  st := confirm_handover(h, false, 0, 0, null);
  perform t.ok(st = 'confirmed' and (select count(*) from reconciliation_items where handover_id = h) = 1, 'G: confirmation of the reversed draft-turned-submitted handover creates the item');
  perform t.err(format('select confirm_handover(%L, true, null, null, null)', h), 'INVALID_TRANSITION', 'G: cannot confirm twice');
end $$;
-- memberships are immutable
do $$ begin
  perform t.err($q$update handover_items set amount = 1$q$, 'permission denied', 'owners cannot update snapshot items');
  perform t.err($q$delete from handover_items$q$, 'permission denied', 'owners cannot delete snapshot items');
end $$;
reset role;
do $$ begin
  perform t.err($q$update handover_items set amount = amount + 1$q$, 'IMMUTABLE_RECORD', 'snapshot items are immutable even for a superuser session');
  perform t.err($q$delete from handover_items$q$, 'IMMUTABLE_RECORD', 'snapshot items cannot be deleted');
end $$;

-- =========================== F-06: invitation claim / provenance / orphans (DB side) ===========================
set role authenticated; select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare sp uuid; begin
  sp := create_salesperson('Claim Carl'); perform t.put('CARL', sp::text);
  perform create_invitation(sp, 'carl@a.test', encode(sha256(convert_to('p0-carl-token', 'UTF8')), 'hex'));
  perform t.put('CARLH', encode(sha256(convert_to('p0-carl-token', 'UTF8')), 'hex'));
  perform t.put('CARLINV', (select id::text from salesperson_invitations where salesperson_id = sp and status = 'pending'));
end $$;
reset role;
insert into auth.users(id, email, raw_app_meta_data) values
  ('c0000000-0000-0000-0000-0000000000c1', 'carl@a.test', jsonb_build_object('collection_invitation', t.get('CARLINV'))),                 -- created by this invitation's flow
  ('c0000000-0000-0000-0000-0000000000c2', 'carl@a.test.other', jsonb_build_object('collection_invitation', 'some-other-invitation')),
  ('c0000000-0000-0000-0000-0000000000c3', 'carl@a.test', '{}'::jsonb);                                                                    -- unmarked (pre-registered) account with the same email
update auth.users set last_sign_in_at = now(), encrypted_password = 'attacker-hash' where id = 'c0000000-0000-0000-0000-0000000000c3';
set role service_role;
do $$ declare c1 jsonb; c2 jsonb; c3 jsonb; n1 uuid; n3 uuid; r jsonb; h text := t.get('CARLH'); begin
  c1 := claim_invitation(h); perform t.ok((c1->>'ok')::boolean and (c1->>'email') = 'carl@a.test', 'first claim succeeds and returns the invitation email');
  n1 := (c1->>'nonce')::uuid;
  c2 := claim_invitation(h); perform t.ok(not (c2->>'ok')::boolean and c2->>'code' = 'IN_PROGRESS', 'a second claim while one is live is refused (IN_PROGRESS)');
  perform release_claim(h, gen_random_uuid()); c2 := claim_invitation(h); perform t.ok(c2->>'code' = 'IN_PROGRESS', 'releasing with a wrong nonce does nothing');
  perform t.err(format('select accept_invitation(%L, %L, %L)', h, 'c0000000-0000-0000-0000-0000000000c1', gen_random_uuid()), 'CLAIM_LOST', 'accept with a nonce that is not the live claim is refused');
  perform t.err(format('select accept_invitation(%L, %L, %L)', h, 'c0000000-0000-0000-0000-0000000000c3', n1), 'ACCOUNT_NOT_CREATED_BY_INVITATION', 'F-06: an unmarked (pre-registered / orphan) account can never be linked, even by the claim holder');
  perform t.err(format('select accept_invitation(%L, %L, %L)', h, 'c0000000-0000-0000-0000-0000000000c2', n1), 'EMAIL_MISMATCH', 'a marked account with another email is refused');
  perform t.ok(not exists (select 1 from profiles where user_id in ('c0000000-0000-0000-0000-0000000000c1','c0000000-0000-0000-0000-0000000000c2','c0000000-0000-0000-0000-0000000000c3')), 'no profile was created by any refused attempt');
  perform t.ok((find_auth_user('carl@a.test')->>'has_profile') is not null, 'find_auth_user is callable by the service role');
  perform release_claim(h, n1); c3 := claim_invitation(h); perform t.ok((c3->>'ok')::boolean, 'releasing with the right nonce allows a fresh claim'); n3 := (c3->>'nonce')::uuid;
  perform t.ok(n3 <> n1, 'every claim gets a fresh nonce');
end $$;
reset role;
-- stale claim takeover: the old holder loses, the new holder wins
update salesperson_invitations set claimed_at = clock_timestamp() - interval '3 minutes' where id = t.inv(t.get('CARLH'));
set role service_role;
do $$ declare c jsonb; n_new uuid; r jsonb; h text := t.get('CARLH'); old_n uuid; begin
  old_n := t.inv_nonce(h);
  c := claim_invitation(h); perform t.ok((c->>'ok')::boolean, 'a claim older than 2 minutes can be taken over'); n_new := (c->>'nonce')::uuid;
  perform t.err(format('select accept_invitation(%L, %L, %L)', h, 'c0000000-0000-0000-0000-0000000000c1', old_n), 'CLAIM_LOST', 'the stale holder can no longer finish');
  r := accept_invitation(h, 'c0000000-0000-0000-0000-0000000000c1', n_new);
  perform t.ok((r->>'ok')::boolean, 'the live holder completes with the provenance-marked account');
  perform t.err(format('select accept_invitation(%L, %L, %L)', h, 'c0000000-0000-0000-0000-0000000000c1', n_new), 'INVITATION_ALREADY_ACCEPTED', 'one invitation, one acceptance');
  perform t.ok((claim_invitation(h)->>'code') = 'ACCEPTED', 'an accepted invitation cannot be claimed again');
end $$;
reset role;
do $$ begin
  perform t.ok((select encrypted_password = 'attacker-hash' and last_sign_in_at is not null from auth.users where id = 'c0000000-0000-0000-0000-0000000000c3'), 'the database never touched the pre-registered account (password hash and sessions intact, not linked)');
  perform t.ok((select count(*) from profiles where salesperson_id = t.get('CARL')::uuid) = 1 and (select user_id from profiles where salesperson_id = t.get('CARL')::uuid) = 'c0000000-0000-0000-0000-0000000000c1', 'the linked identity is exactly the invited, provenance-marked user');
  perform t.ok(exists (select 1 from audit_logs where action = 'invitation_accepted' and entity_id = t.get('CARLINV')::uuid), 'acceptance audited');
end $$;
-- expired invitation: claim refuses and records expiry
set role authenticated; select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare sp uuid; begin sp := create_salesperson('Expiry Eve'); perform create_invitation(sp, 'eve@a.test', encode(sha256(convert_to('p0-eve', 'UTF8')), 'hex')); perform t.put('EVEH', encode(sha256(convert_to('p0-eve', 'UTF8')), 'hex')); end $$;
reset role; update salesperson_invitations set expires_at = now() - interval '1 minute' where id = t.inv(t.get('EVEH'));
set role service_role;
do $$ begin
  perform t.ok((claim_invitation(t.get('EVEH'))->>'code') = 'EXPIRED', 'expired invitation cannot be claimed');
  perform t.ok((select status = 'expired' from salesperson_invitations where id = t.inv(t.get('EVEH'))), 'expiry status persisted by the claim attempt');
end $$;
reset role;

-- =========================== isolation of the new objects ===========================
set role authenticated; select t.claim('b1000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.ok((select count(*) from handover_items) = 0, 'owner B sees no handover_items of business A');
  perform t.err(format('select handover_check(%L)', t.get('H1')), 'HANDOVER_NOT_FOUND', 'owner B cannot run handover_check on A''s handover');
  perform t.err(format('select confirm_handover(%L, true, null, null, null)', t.get('H1')), 'HANDOVER_NOT_FOUND', 'owner B still cannot confirm A''s handover');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000f01');
do $$ begin
  perform t.ok((select count(*) from handover_items) = 0, 'RLS: a salesperson reads 0 rows of handover_items');
  perform t.err($q$insert into handover_items(business_id, handover_id, kind, channel, amount) values (gen_random_uuid(), gen_random_uuid(), 'verified', 'cash', 1)$q$, 'permission denied', 'a salesperson cannot write handover_items');
  perform t.err($q$select handover_check(gen_random_uuid())$q$, 'NOT_AUTHORIZED', 'salesperson cannot run handover_check');
  perform t.err($q$select * from _handover_items(gen_random_uuid(), 'period', null, null, null, null)$q$, 'permission denied', 'internal _handover_items is not callable');
  perform t.err($q$select _handover_reversed(gen_random_uuid())$q$, 'permission denied', 'internal _handover_reversed is not callable');
end $$;
reset role; set role anon;
do $$ begin
  perform t.err($q$select claim_invitation('x')$q$, 'permission denied', 'anon cannot claim invitations');
  perform t.err($q$select sp_my_submissions()$q$, 'permission denied', 'anon cannot call the re-created sp_my_submissions');
  perform t.err($q$select handover_check(gen_random_uuid())$q$, 'permission denied', 'anon cannot call handover_check');
end $$;
reset role;
do $$ begin
  perform t.ok(not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and (has_function_privilege('public', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))), 'no public function is executable by PUBLIC or anon after 0004');
  perform t.ok(not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prosecdef and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%')), 'every SECURITY DEFINER function still pins search_path');
  perform t.ok(not exists (select 1 from pg_proc p where p.proname in ('claim_invitation','release_claim','accept_invitation','find_auth_user','invitation_lookup') and has_function_privilege('authenticated', p.oid, 'execute')), 'invitation server functions are not executable by authenticated');
end $$;

-- =========================== verify_submission must refuse to overpay (mutation M6 survived the original suite) ===========================
set role authenticated; select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare b uuid; a uuid; r jsonb; sid uuid; begin
  b := t.bill(500); a := assign_bills('a3000000-0000-0000-0000-000000000f01', array[b], 'overpay test');
  perform t.claim('a2000000-0000-0000-0000-000000000f01'); r := submit_collection(b, 400, 'cash', null, null, null, 'rita-overpay-0001'); sid := (r->>'submission_id')::uuid;
  perform t.claim('a1000000-0000-0000-0000-000000000001');
  perform record_collection(jsonb_build_array(jsonb_build_object('bill_id', b, 'amount', '400')), null, 'cash', 'owner', null, null, null, 'owner-overpay-0001');   -- owner entry is allowed up to the balance
  perform t.err(format('select verify_submission(%L)', sid), 'OVERPAYMENT', 'verify refuses when the owner already collected the balance (400 + 400 > 500)');
  perform t.ok((select balance = 100 and collected = 400 from bill_balances where bill_id = b), 'ledger unchanged by the refused verification (collected 400, balance 100)');
  perform t.ok((select status = 'pending' from collection_submissions where id = sid), 'the submission stays pending for the owner to reject');
  perform record_collection(jsonb_build_array(jsonb_build_object('bill_id', b, 'amount', '100')), null, 'cash', 'owner', null, null, null, 'owner-overpay-0002');
  perform t.ok((select balance = 0 and is_archived from bill_balances where bill_id = b), 'bill now fully paid by the owner');
  perform t.err(format('select verify_submission(%L)', sid), 'OVERPAYMENT', 'still refused once the bill is fully paid');
  perform reject_submission(sid, 'bill was paid directly to the owner');
  perform t.ok((select sum(case when kind = 'payment' then amount else -amount end) = 500 from payments where bill_id = b), 'ledger total never exceeded the bill amount (500)');
end $$;
reset role;

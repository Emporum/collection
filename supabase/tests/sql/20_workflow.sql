-- End-to-end financial workflow against real PostgreSQL semantics (stub auth only).
set role authenticated;
reset role;
create function t.sub(b uuid, amt numeric, m text, k text) returns jsonb language sql as
  $$ select submit_collection(b, amt, m, null, null, null, k) $$;
create function t.bal(b uuid) returns numeric language sql as $$ select balance from bill_balances where bill_id = b $$;
create function t.item_state(b uuid) returns text language sql as
  $$ select coalesce((select status || ':' || coalesce(release_reason, '-') from collection_assignment_items where bill_id = b order by released_at desc nulls first limit 1), 'none') $$;
grant execute on all functions in schema t to authenticated;
grant select on all tables in schema t to authenticated;

set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare v uuid; i int; begin
  for i in 1..8 loop
    select bill_id into v from create_bill('T-', i, 0, (array[1000,500,300,400,200,1000,200,1000])[i], null, null, 'owner-only note ' || i, (select id from public.routes where business_id = current_business_id() order by id limit 1));
    perform t.put('B' || i, v::text);
  end loop;
end $$;

-- ---------- A. assignment, one-bill submissions, reservation, idempotency ----------
do $$ declare b1 uuid := t.get('B1')::uuid; b2 uuid := t.get('B2')::uuid; r jsonb; a uuid; begin
  a := assign_bills('a3000000-0000-0000-0000-000000000001', array[b1, b2, t.get('B8')::uuid], 'first batch');
  perform t.put('ASG1', a::text);
  perform t.err(format('select assign_bills(%L, array[%L::uuid], null)', 'a3000000-0000-0000-0000-000000000002', b1), 'ALREADY_ASSIGNED', 'bill cannot be actively assigned twice');
  perform t.err(format('select assign_bills(%L, array[%L::uuid, %L::uuid], null)', 'a3000000-0000-0000-0000-000000000002', t.get('B3'), t.get('B3')), 'DUPLICATE_BILL_IN_REQUEST', 'duplicate bill ids in one request rejected');
  perform t.err(format('select assign_bills(%L, array[%L::uuid], null)', 'b3000000-0000-0000-0000-000000000001', t.get('B3')), 'SALESPERSON_NOT_FOUND', 'cannot assign to another business''s salesperson');
  perform t.err(format('select assign_bills(%L, array[]::uuid[], null)', 'a3000000-0000-0000-0000-000000000002'), 'NO_BILLS', 'empty assignment rejected');
  -- additional assignments are allowed any time
  perform assign_bills('a3000000-0000-0000-0000-000000000001', array[t.get('B4')::uuid], 'additional');
  perform t.ok(t.item_state(b1) = 'active:-', 'assignment is active immediately');
end $$;

select t.claim('a2000000-0000-0000-0000-000000000001');   -- salesperson S1
do $$ declare b1 uuid := t.get('B1')::uuid; b2 uuid := t.get('B2')::uuid; r jsonb; r2 jsonb; today date := (now() at time zone 'Asia/Kolkata')::date; begin
  perform t.ok((select count(*) from sp_my_bills()) = 4, 'S1 sees exactly their 4 assigned bills');
  r := t.sub(b1, 400, 'cash', 'key-b1-0001');
  perform t.ok(r->>'result' = 'created' and r->>'status' = 'pending', 'valid partial submission is created as pending');
  perform t.put('SUB1', r->>'submission_id');
  r2 := t.sub(b1, 400, 'cash', 'key-b1-0001');
  perform t.ok(r2->>'result' = 'duplicate' and r2->>'submission_id' = r->>'submission_id', 'same key + same request returns the ORIGINAL submission (not a new record)');
  perform t.err(format('select t.sub(%L, 401, ''cash'', ''key-b1-0001'')', b1), 'IDEMPOTENCY_CONFLICT', 'same key with a different amount is an explicit conflict');
  perform t.err(format('select t.sub(%L, 700, ''upi'', ''key-b1-0002'')', b1), 'OVERPAYMENT', 'second submission cannot reserve more than available (600)');
  r := t.sub(b1, 600, 'upi', 'key-b1-0003');
  perform t.put('SUB2', r->>'submission_id');
  perform t.ok(r->>'result' = 'created', 'submission for exactly the remaining balance is allowed (full payment pending)');
  perform t.err(format('select t.sub(%L, 1, ''cash'', ''key-b1-0004'')', b1), 'OVERPAYMENT', 'nothing left to reserve');
  perform t.ok((select count(*) from sp_my_submissions() where bill_number = 'T-1') = 2, 'duplicates created no extra rows');
  perform t.err(format('select t.sub(%L, 0, ''cash'', ''key-b1-0005'')', b1), 'INVALID_AMOUNT', 'zero amount rejected');
  perform t.err(format('select t.sub(%L, -5, ''cash'', ''key-b1-0006'')', b1), 'INVALID_AMOUNT', 'negative amount rejected');
  perform t.err(format('select t.sub(%L, 10.005, ''cash'', ''key-b1-0007'')', b2), 'INVALID_AMOUNT', '3-decimal amount rejected, never rounded');
  perform t.err(format('select t.sub(%L, 10, ''bitcoin'', ''key-b1-0008'')', b2), 'INVALID_METHOD', 'unknown payment method rejected');
  perform t.err(format('select submit_collection(%L, 10, ''cash'', %L, null, null, ''key-b1-0009'')', b2, today + 1), 'FUTURE_DATE', 'future payment date rejected');
  perform t.err(format('select submit_collection(%L, 10, ''cash'', %L, null, null, ''short'')', b2, today), 'IDEMPOTENCY_KEY_REQUIRED', 'idempotency key required');
  perform t.err(format('select t.sub(%L, 10, ''cash'', ''key-b3-0001'')', t.get('B3')), 'NOT_ASSIGNED', 'cannot collect an unassigned bill');
  perform t.ok((select count(*) from payments where bill_id = b1) = 0 and t.bal(b1) is null, 'sanity: salesperson has no direct view of the ledger'); 
end $$;

-- other salespeople / businesses cannot collect S1's bill
select t.claim('a2000000-0000-0000-0000-000000000002');
do $$ begin perform t.err(format('select t.sub(%L, 10, ''cash'', ''key-s2-0001'')', t.get('B1')), 'NOT_ASSIGNED', 'S2 cannot collect S1''s bill'); end $$;
select t.claim('b2000000-0000-0000-0000-000000000001');
do $$ begin perform t.err(format('select t.sub(%L, 10, ''cash'', ''key-sb-0001'')', t.get('B1')), 'NOT_ASSIGNED', 'salesperson of another business cannot collect it'); end $$;
select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.err(format('select verify_submission(%L)', t.get('SUB1')), 'NOT_AUTHORIZED', 'salesperson cannot verify (even their own)');
  perform t.err(format('select reject_submission(%L, ''nope'')', t.get('SUB1')), 'NOT_AUTHORIZED', 'salesperson cannot reject');
end $$;

-- ---------- B. owner verification: pending never archives; verified closes ----------
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare b1 uuid := t.get('B1')::uuid; r jsonb; begin
  perform t.ok(t.bal(b1) = 1000 and not (select is_archived from bill_balances where bill_id = b1), 'pending full-payment submission leaves ledger balance 1000 and bill NOT archived');
  perform t.ok(t.item_state(b1) = 'active:-', 'assignment stays open while pending');
  r := verify_submission(t.get('SUB1')::uuid);
  perform t.ok(r->>'result' = 'verified' and t.bal(b1) = 600, 'verification inserts the payment: balance 600');
  perform t.ok(not (r->>'bill_paid')::boolean and t.item_state(b1) = 'active:-', 'partial verified payment keeps assignment open');
  perform t.err(format('select verify_submission(%L)', t.get('SUB1')), 'ALREADY_VERIFIED', 'a verified submission cannot be verified again');
  perform t.ok((select count(*) from payments where submission_id = t.get('SUB1')::uuid) = 1, 'exactly one ledger row per verified submission');
  r := verify_submission(t.get('SUB2')::uuid);
  perform t.ok((r->>'bill_paid')::boolean and t.bal(b1) = 0 and (select is_archived from bill_balances where bill_id = b1), 'verified full payment: balance 0 and bill archived');
  perform t.ok(t.item_state(b1) = 'closed:paid', 'assignment item closed with reason paid after verified full payment');
  perform t.ok((select verification_status from payments where submission_id = t.get('SUB2')::uuid) = 'verified', 'ledger row marked verified');
end $$;

-- ---------- C. rejection releases reservation; corrections ----------
select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ declare b2 uuid := t.get('B2')::uuid; r jsonb; begin
  r := t.sub(b2, 200, 'cash', 'key-b2-0001'); perform t.put('SUB3', r->>'submission_id');
  perform t.ok((select available from sp_my_bills() where bill_id = b2) = 300, 'pending 200 reserves: available becomes 300');
end $$;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.err(format('select reject_submission(%L, '''')', t.get('SUB3')), 'REASON_REQUIRED', 'rejection needs a reason');
  perform reject_submission(t.get('SUB3')::uuid, 'amount does not match receipt');
  perform t.ok((select status from collection_submissions where id = t.get('SUB3')::uuid) = 'rejected', 'submission marked rejected, history kept');
  perform t.ok((select count(*) from payments where bill_id = t.get('B2')::uuid) = 0, 'rejected submission never enters the ledger');
  perform t.err(format('select reject_submission(%L, ''again please'')', t.get('SUB3')), 'NOT_PENDING', 'rejected submission cannot be rejected/verified again');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ declare b2 uuid := t.get('B2')::uuid; r jsonb; c uuid; begin
  perform t.ok((select available from sp_my_bills() where bill_id = b2) = 500, 'rejection released the reservation');
  r := t.sub(b2, 500, 'cash', 'key-b2-0002'); perform t.put('SUB4', r->>'submission_id');   -- resubmission allowed
  c := request_correction(t.get('SUB4')::uuid, 450, null, null, null, null, 'counted wrong');
  perform t.put('COR1', c::text);
  perform t.err(format('select request_correction(%L, 440, null, null, null, null, ''again'')', t.get('SUB4')), 'CORRECTION_ALREADY_PENDING', 'only one pending correction per submission');
  perform t.err(format('select request_correction(%L, 1, null, null, null, null, '''')', t.get('SUB4')), 'REASON_REQUIRED', 'correction reason required');
  perform t.err(format('select request_correction(%L, null, null, null, null, null, ''x y z'')', t.get('SUB4')), 'NOTHING_TO_CORRECT', 'empty correction rejected');
  perform t.err(format('select verify_submission(%L)', t.get('SUB4')), 'NOT_AUTHORIZED', 'salesperson still cannot verify');
  perform t.err(format('select decide_correction(%L, true, null)', c), 'NOT_AUTHORIZED', 'salesperson cannot approve their own correction');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000002');
do $$ begin perform t.err(format('select request_correction(%L, 1, null, null, null, null, ''not mine'')', t.get('SUB4')), 'SUBMISSION_NOT_FOUND', 'another salesperson cannot request a correction on it'); end $$;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.err(format('select verify_submission(%L)', t.get('SUB4')), 'CORRECTION_PENDING', 'verification waits for the pending correction decision');
  perform decide_correction(t.get('COR1')::uuid, true, 'ok');
  perform t.ok((select amount from collection_submissions where id = t.get('SUB4')::uuid) = 450 and (select status from collection_submissions where id = t.get('SUB4')::uuid) = 'pending',
    'approved correction applies the new amount and the submission stays PENDING');
  perform t.ok((select original_amount from payment_correction_requests where id = t.get('COR1')::uuid) = 500, 'original values preserved on the correction record');
  perform t.err(format('select decide_correction(%L, false, ''late'')', t.get('COR1')), 'NOT_PENDING', 'a decided correction cannot be decided twice');
  perform verify_submission(t.get('SUB4')::uuid);
  perform t.ok(t.bal(t.get('B2')::uuid) = 50, 'verified corrected amount 450: balance 50');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ declare c uuid; r jsonb; begin
  perform t.err(format('select request_correction(%L, 1, null, null, null, null, ''too late'')', t.get('SUB4')), 'ALREADY_VERIFIED', 'verified payments cannot be corrected by the salesperson');
  r := t.sub(t.get('B2')::uuid, 50, 'upi', 'key-b2-0003'); perform t.put('SUB5', r->>'submission_id');
  c := request_correction(t.get('SUB5')::uuid, 60, null, null, null, null, 'typo'); perform t.put('COR2', c::text);
end $$;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.err(format('select decide_correction(%L, true, null)', t.get('COR2')), 'OVERPAYMENT', 'approving a correction cannot bypass the balance check');
  perform t.err(format('select decide_correction(%L, false, '''')', t.get('COR2')), 'NOTE_REQUIRED', 'rejecting a correction needs a reason');
  perform decide_correction(t.get('COR2')::uuid, false, 'amount is right');
  perform t.ok((select status from payment_correction_requests where id = t.get('COR2')::uuid) = 'rejected' and (select amount from collection_submissions where id = t.get('SUB5')::uuid) = 50,
    'rejected correction leaves the original submission unchanged');
  perform verify_submission(t.get('SUB5')::uuid);
  perform t.ok(t.bal(t.get('B2')::uuid) = 0, 'B2 fully paid after verification');
  perform t.ok(t.item_state(t.get('B2')::uuid) = 'closed:paid', 'B2 item closed (paid)');
  perform t.ok((select status from collection_assignments where id = t.get('ASG1')::uuid) = 'open', 'assignment stays open: B8 (and its siblings) still active');
end $$;

-- ---------- D. handovers: cash and digital separate, pending distinguished, owner-only ----------
select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.sub(t.get('B8')::uuid, 250, 'cash', 'key-b8-0001');
  perform t.sub(t.get('B8')::uuid, 100, 'upi', 'key-b8-0002');
  perform t.err($q$select record_handover('period', null, 'a3000000-0000-0000-0000-000000000001', current_date, current_date, null, 1, 1, null)$q$, 'NOT_AUTHORIZED', 'salesperson cannot record a handover');
  perform t.err(format('select confirm_handover(%L, true, null, null, null)', gen_random_uuid()), 'NOT_AUTHORIZED', 'salesperson cannot confirm a handover');
  perform t.err(format('select resolve_handover(%L, ''fine'')', gen_random_uuid()), 'NOT_AUTHORIZED', 'salesperson cannot resolve a handover');
end $$;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare today date := (now() at time zone 'Asia/Kolkata')::date; p jsonb; h uuid; st text; begin
  p := handover_preview('period', null, 'a3000000-0000-0000-0000-000000000001', today, today);
  perform t.ok((p->>'cash_verified')::numeric = 850 and (p->>'cash_pending')::numeric = 250 and (p->>'cash_expected')::numeric = 1100, 'expected cash = verified 850 + pending 250 (shown separately)');
  perform t.ok((p->>'digital_verified')::numeric = 650 and (p->>'digital_pending')::numeric = 100 and (p->>'digital_expected')::numeric = 750, 'digital tracked separately: verified 650 + pending 100');
  perform t.err(format('select record_handover(''period'', null, %L, %L, %L, null, 10.005, 0, null)', 'a3000000-0000-0000-0000-000000000001', today, today), 'INVALID_AMOUNT', 'handover amount with 3 decimals rejected, not rounded');
  perform t.err(format('select record_handover(''period'', null, %L, %L, %L, null, 1, 1, null)', 'b3000000-0000-0000-0000-000000000001', today, today), 'SALESPERSON_NOT_FOUND', 'cannot record for another business''s salesperson');
  h := record_handover('period', null, 'a3000000-0000-0000-0000-000000000001', today, today, today, 1100, 750, 'n'); perform t.put('H1', h::text);
  perform t.ok((select status from cash_handovers where id = h) = 'submitted', 'recorded handover is submitted, not complete');
  perform t.err(format('select confirm_handover(%L, false, 1000, 750, null)', h), 'DISCREPANCY_REASON_REQUIRED', 'shortfall requires a reason');
  st := confirm_handover(h, false, 1000, 750, 'owner counted 1000 cash');
  perform t.ok(st = 'disputed', 'shortfall -> disputed');
  perform t.ok((select cash_discrepancy from cash_handovers where id = h) = 100 and (select digital_discrepancy from cash_handovers where id = h) = 0 and (select cash_reported from cash_handovers where id = h) = 1100,
    'discrepancy recorded; reported amount preserved');
  perform t.err(format('select confirm_handover(%L, true, null, null, null)', h), 'INVALID_TRANSITION', 'cannot confirm twice');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.ok((select status = 'disputed' and confirmed_cash = 1000 and expected_cash = 1100 from sp_my_handovers() limit 1), 'salesperson sees their own disputed handover with confirmed vs expected');
  perform t.err(format('select resolve_handover(%L, ''I disagree'')', t.get('H1')), 'NOT_AUTHORIZED', 'salesperson cannot resolve their discrepancy');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000002');
do $$ begin perform t.ok((select count(*) from sp_my_handovers()) = 0, 'another salesperson sees none of S1''s handovers'); end $$;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare h2 uuid; h3 uuid; st text; begin
  perform t.err(format('select resolve_handover(%L, '''')', t.get('H1')), 'NOTE_REQUIRED', 'resolution needs a note');
  perform resolve_handover(t.get('H1')::uuid, 'short 100 written off by owner');
  perform t.ok((select status = 'resolved' and expected_amount = 1100 and received_amount = 1000 and cash_discrepancy = 100 and resolved_by is not null from cash_handovers where id = t.get('H1')::uuid),
    'resolved: original amounts and discrepancy preserved, resolver recorded');
  -- assignment-based handover, confirm reported total (assignment 1: B1,B2 payments + B8 pending) -> use only completed bills' payments via a fresh scope
  h2 := record_handover('assignment', t.get('ASG1')::uuid, null, null, null, null, 850, 650 + 0, null);
  -- expected for the assignment includes pending B8: cash 850+250, digital 650+100, so reporting 850/650 is a shortfall -> disputed
  st := confirm_handover(h2, true, null, null, 'reported excludes pending items');
  perform t.ok(st = 'disputed', 'confirming the reported total below expected is disputed (needs reason)');
  perform t.put('H2', h2::text);
  h3 := record_handover('assignment', t.get('ASG1')::uuid, null, null, null, null, 1100, 750, null, 'draft');
  perform t.ok((select status from cash_handovers where id = h3) = 'draft', 'draft handover supported');
  perform submit_handover(h3);
  st := confirm_handover(h3, true, null, null, null);
  perform t.ok(st = 'confirmed' and (select received_amount = 1100 and digital_verified = 750 from cash_handovers where id = h3), 'confirm reported totals: confirmed with no discrepancy');
  perform t.put('H3', h3::text);
end $$;

-- ---------- E. reversal after handover -> reconciliation, no silent change ----------
do $$ declare pay uuid; rev uuid; n int; before_h jsonb; begin
  select id into pay from payments where submission_id = t.get('SUB5')::uuid;
  select to_jsonb(h) into before_h from cash_handovers h where id = t.get('H3')::uuid;
  perform t.err(format('select reverse_payment(%L, '''')', pay), 'REASON_REQUIRED', 'reversal requires a reason');
  rev := reverse_payment(pay, 'customer cheque bounced');
  perform t.err(format('select reverse_payment(%L, ''again'')', pay), 'ALREADY_REVERSED', 'duplicate reversal rejected');
  perform t.ok(t.bal(t.get('B2')::uuid) = 50 and not (select is_archived from bill_balances where bill_id = t.get('B2')::uuid), 'reversal restores balance 50 and un-archives the bill');
  perform t.ok((select count(*) from payments where id = pay) = 1, 'original payment preserved');
  perform t.ok((select assignment_id is null from bill_balances where bill_id = t.get('B2')::uuid), 'bill is NOT automatically reassigned to the original salesperson');
  select count(*) into n from reconciliation_items where reversal_id = rev;
  perform t.ok(n = 3, 'reversal created reconciliation items for each completed handover that included it (H1, H2, H3)');
  perform t.ok((select to_jsonb(h) from cash_handovers h where id = t.get('H3')::uuid) = before_h, 'completed handover row unchanged by the reversal');
  perform t.ok((select channel = 'digital' and amount = 50 from reconciliation_items where reversal_id = rev and handover_id = t.get('H3')::uuid), 'reconciliation item records channel and amount');
  perform t.err(format('select resolve_reconciliation(%L, '''')', (select id from reconciliation_items where reversal_id = rev limit 1)), 'NOTE_REQUIRED', 'reconciliation needs a decision note');
  perform resolve_reconciliation((select id from reconciliation_items where reversal_id = rev limit 1), 'deduct 50 from next handover');
  perform t.ok((select count(*) from reconciliation_items where reversal_id = rev and status = 'open') = 2, 'owner resolves items one at a time');
  -- owner explicitly reassigns
  perform assign_bills('a3000000-0000-0000-0000-000000000002', array[t.get('B2')::uuid], 'explicit reassignment after reversal');
  perform t.ok(t.item_state(t.get('B2')::uuid) = 'active:-', 'owner explicitly assigned the restored bill (to a different salesperson)');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.err($q$select reverse_payment(gen_random_uuid(), 'x y z')$q$, 'NOT_AUTHORIZED', 'salesperson cannot reverse payments');
  perform t.err(format('select resolve_reconciliation(%L, ''no'')', gen_random_uuid()), 'NOT_AUTHORIZED', 'salesperson cannot resolve reconciliation');
end $$;

-- ---------- F. returns ----------
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin perform assign_bills('a3000000-0000-0000-0000-000000000002', array[t.get('B3')::uuid], 'for return test'); end $$;
select t.claim('a2000000-0000-0000-0000-000000000002');
do $$ declare rq uuid; begin
  perform t.err(format('select request_return(%L, '''')', t.get('B3')), 'REASON_REQUIRED', 'return needs a reason');
  perform t.err(format('select request_return(%L, ''not mine'')', t.get('B1')), 'NOT_ASSIGNED', 'cannot request return for a bill that is not yours');
  rq := request_return(t.get('B3')::uuid, 'customer disputes the bill'); perform t.put('RQ1', rq::text);
  perform t.ok((select return_pending from sp_my_bills() where bill_id = t.get('B3')::uuid), 'return request marks the bill pending-return');
  perform t.err(format('select t.sub(%L, 10, ''cash'', ''key-b3-0002'')', t.get('B3')), 'RETURN_PENDING', 'collection blocked immediately by a pending return');
  perform t.err(format('select request_return(%L, ''again please'')', t.get('B3')), 'RETURN_PENDING', 'no second return request while one is pending');
  perform t.err(format('select decide_return(%L, true, null)', rq), 'NOT_AUTHORIZED', 'salesperson cannot approve their own return');
end $$;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.err(format('select decide_return(%L, false, '''')', t.get('RQ1')), 'NOTE_REQUIRED', 'rejecting a return needs a reason');
  perform decide_return(t.get('RQ1')::uuid, false, 'bill is valid, keep collecting');
  perform t.ok(t.item_state(t.get('B3')::uuid) = 'active:-' and (select status from return_requests where id = t.get('RQ1')::uuid) = 'rejected', 'rejected return reactivates collection, request preserved');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000002');
do $$ declare rq uuid; r jsonb; begin
  r := t.sub(t.get('B3')::uuid, 100, 'cash', 'key-b3-0003'); perform t.put('SUB6', r->>'submission_id');
  rq := request_return(t.get('B3')::uuid, 'customer moved away'); perform t.put('RQ2', rq::text);
end $$;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin
  perform decide_return(t.get('RQ2')::uuid, true, null);
  perform t.ok(t.item_state(t.get('B3')::uuid) = 'released:returned' and (select returned_at is not null from collection_assignment_items where bill_id = t.get('B3')::uuid), 'approved return releases the assignment (reason: returned)');
  perform t.ok((select assignment_id is null from bill_balances where bill_id = t.get('B3')::uuid), 'bill back in the unassigned pool');
  perform t.ok((select status from collection_submissions where id = t.get('SUB6')::uuid) = 'pending', 'pending submission preserved for owner review after release');
  perform verify_submission(t.get('SUB6')::uuid);
  perform t.ok(t.bal(t.get('B3')::uuid) = 200, 'owner can still verify the earlier pending submission (balance 200)');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000002');
do $$ begin perform t.err(format('select t.sub(%L, 10, ''cash'', ''key-b3-0004'')', t.get('B3')), 'NOT_ASSIGNED', 'released bill cannot be collected under the old assignment'); end $$;

-- ---------- G. reassignment ----------
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin
  perform t.err(format('select reassign_bill(%L, %L, ''move'')', t.get('B4'), 'a3000000-0000-0000-0000-000000000001'), 'SAME_SALESPERSON', 'cannot reassign to the current holder');
  perform t.err(format('select reassign_bill(%L, %L, '''')', t.get('B4'), 'a3000000-0000-0000-0000-000000000002'), 'REASON_REQUIRED', 'reassignment needs a reason');
  perform t.err(format('select reassign_bill(%L, %L, ''move'')', t.get('B4'), 'b3000000-0000-0000-0000-000000000001'), 'SALESPERSON_NOT_FOUND', 'cannot reassign into another business');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000002');
do $$ begin perform request_return(t.get('B2')::uuid, 'wrong bill given to me'); end $$;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ begin
  perform reassign_bill(t.get('B4')::uuid, 'a3000000-0000-0000-0000-000000000002', 'S1 is overloaded');
  perform t.ok((select release_reason from collection_assignment_items where bill_id = t.get('B4')::uuid and released_at is not null) = 'reassigned', 'old assignment released (reassigned) and kept as history');
  perform reassign_bill(t.get('B2')::uuid, 'a3000000-0000-0000-0000-000000000003', 'reassign during pending return');
  perform t.ok((select status from return_requests where bill_id = t.get('B2')::uuid) = 'cancelled', 'pending return request is cancelled by reassignment');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ begin perform t.err(format('select t.sub(%L, 10, ''cash'', ''key-b4-0001'')', t.get('B4')), 'NOT_ASSIGNED', 'old salesperson cannot collect after reassignment'); end $$;
select t.claim('a2000000-0000-0000-0000-000000000002');
do $$ begin perform t.ok((select count(*) from sp_my_bills() where bill_number = 'T-4') = 1, 'new salesperson sees the reassigned bill'); end $$;

-- ---------- H. deactivation ----------
select t.claim('a2000000-0000-0000-0000-000000000003');
do $$ begin perform t.sub(t.get('B2')::uuid, 20, 'cash', 'key-s3-0001'); end $$;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare r jsonb; begin
  perform assign_bills('a3000000-0000-0000-0000-000000000003', array[t.get('B5')::uuid], 'x');
  r := deactivate_salesperson('a3000000-0000-0000-0000-000000000003', 'left the company');
  perform t.ok((r->>'released_bills')::int = 2, 'deactivation released both outstanding bills');
  perform t.ok(t.item_state(t.get('B5')::uuid) = 'released:deactivated', 'release reason deactivated');
  perform t.ok((select status from collection_submissions where salesperson_id = 'a3000000-0000-0000-0000-000000000003' and amount = 20) = 'pending', 'pending submission preserved for owner review');
  perform t.err(format('select assign_bills(%L, array[%L::uuid], null)', 'a3000000-0000-0000-0000-000000000003', t.get('B5')), 'SALESPERSON_NOT_FOUND', 'cannot assign to an inactive salesperson');
  perform t.err(format('select deactivate_salesperson(%L, ''again'')', 'a3000000-0000-0000-0000-000000000003'), 'ALREADY_INACTIVE', 'double deactivation rejected');
  perform t.ok((select count(*) from payments where salesperson_id = 'a3000000-0000-0000-0000-000000000003') = 0 and (select count(*) from collection_assignments where salesperson_id = 'a3000000-0000-0000-0000-000000000003') >= 1, 'assignment history retained');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000003');
do $$ begin
  perform t.ok((whoami()->>'active')::boolean = false, 'deactivated salesperson''s whoami reports inactive (app denies access)');
  perform t.err($q$select * from sp_my_bills()$q$, 'NOT_AUTHORIZED', 'deactivated: cannot read assigned bills');
  perform t.err($q$select t.sub(gen_random_uuid(), 10, 'cash', 'key-s3-0002')$q$, 'NOT_AUTHORIZED', 'deactivated: cannot submit collections (old session still fails closed)');
  perform t.err($q$select request_return(gen_random_uuid(), 'zzz zzz')$q$, 'NOT_AUTHORIZED', 'deactivated: cannot request returns');
  perform t.err($q$select request_correction(gen_random_uuid(), 1, null, null, null, null, 'zzz')$q$, 'NOT_AUTHORIZED', 'deactivated: cannot request corrections');
  perform t.ok((select count(*) from salespersons) = 0, 'deactivated: no table rows visible');
end $$;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare sid uuid; begin
  select s.id into sid from collection_submissions s where s.salesperson_id = 'a3000000-0000-0000-0000-000000000003' and s.status = 'pending' limit 1;
  perform verify_submission(sid);
  perform t.ok((select c.status from collection_submissions c where c.id = sid) = 'verified', 'owner can still verify a deactivated salesperson''s pending submission');
  perform reactivate_salesperson('a3000000-0000-0000-0000-000000000003');
  perform t.ok(true, 'owner can reactivate');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000003');
do $$ begin perform t.ok((whoami()->>'active')::boolean, 'reactivated salesperson regains access'); end $$;

-- ---------- I. owner multi-bill entry (existing workflow preserved) ----------
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare r jsonb; r2 jsonb; today date := (now() at time zone 'Asia/Kolkata')::date; items jsonb; begin
  items := jsonb_build_array(jsonb_build_object('bill_id', t.get('B6'), 'amount', '300.00'), jsonb_build_object('bill_id', t.get('B7'), 'amount', '200'));
  r := record_collection(items, null, 'cash', 'owner', null, null, null, 'owner-key-0001');
  perform t.ok(r->>'result' = 'recorded' and (r->>'count')::int = 2 and t.bal(t.get('B7')::uuid) = 0 and (select is_archived from bill_balances where bill_id = t.get('B7')::uuid), 'owner multi-bill entry records 2 payments, verified immediately, B7 archived');
  r2 := record_collection(items, null, 'cash', 'owner', null, null, null, 'owner-key-0001');
  perform t.ok(r2->>'result' = 'duplicate' and (r2->>'count')::int = 2, 'owner retry returns an explicit duplicate result');
  perform t.ok((select count(*) from payments where bill_id in (t.get('B6')::uuid, t.get('B7')::uuid)) = 2, 'retry created no extra payments');
  perform t.err(format('select record_collection(%L::jsonb, null, ''cash'', ''o'', null, null, null, ''owner-key-0001'')', jsonb_build_array(jsonb_build_object('bill_id', t.get('B6'), 'amount', '301.00'))), 'IDEMPOTENCY_CONFLICT', 'same key with different payload is a conflict');
  perform t.err(format('select record_collection(%L::jsonb, null, ''cash'', ''o'', null, null, null, ''owner-key-0002'')', jsonb_build_array(jsonb_build_object('bill_id', t.get('B6'), 'amount', '800'))), 'OVERPAYMENT', 'owner overpayment rejected');
  perform t.err(format('select record_collection(%L::jsonb, %L, ''cash'', ''o'', null, null, null, ''owner-key-0003'')', jsonb_build_array(jsonb_build_object('bill_id', t.get('B6'), 'amount', '1')), today - 400), 'DATE_BEFORE_BILL', 'payment dated before the bill rejected');
  perform t.err(format('select record_collection(%L::jsonb, %L, ''cash'', ''o'', null, null, null, ''owner-key-0004'')', jsonb_build_array(jsonb_build_object('bill_id', t.get('B6'), 'amount', '1')), today + 3), 'FUTURE_DATE', 'future date rejected');
  perform t.err(format('select record_collection(%L::jsonb, null, ''cash'', ''o'', null, null, null, ''owner-key-0005'')', jsonb_build_array(jsonb_build_object('bill_id', t.get('B6'), 'amount', '0.001'))), 'INVALID_AMOUNT', 'sub-paisa precision rejected');
  perform t.ok((select verification_status from payments where bill_id = t.get('B6')::uuid) = 'verified', 'owner-entered payment stored as verified');
end $$;

-- ---------- J. audit trail ----------
do $$ declare a text; begin
  foreach a in array array['collection_submitted','collection_verified','collection_rejected','correction_requested','correction_approved','correction_rejected','return_requested','return_approved','return_rejected',
     'assignment_created','assignment_reassigned','payment_reversed','handover_submitted','handover_confirmed','handover_disputed','handover_resolved','reconciliation_created','reconciliation_resolved','salesperson_deactivated','salesperson_activated','archived','assignment_released'] loop
    perform t.ok(exists (select 1 from audit_logs where action = a), 'audit event exists: ' || a);
  end loop;
  perform t.ok((select user_id = 'a2000000-0000-0000-0000-000000000001' and actor_role = 'salesperson' from audit_logs where action = 'collection_submitted' order by created_at limit 1), 'submission audit actor is the authenticated salesperson (derived server-side)');
  perform t.ok((select previous_values->>'status' = 'pending' and new_values->>'status' = 'verified' from audit_logs where action = 'collection_verified' limit 1), 'verification audit records previous and new values');
  perform t.ok((select actor_role = 'owner' from audit_logs where action = 'handover_resolved' limit 1), 'owner actions carry actor role owner');
end $$;
reset role;

# Staging checklist for 1.2

Use a **separate** Supabase project and a separate deployment, with invented data only. Tick each box only when you have seen
the expected result. Written for Vercel; on another host, do the equivalent in step B. None of this has been run on hosted services.

## A. Database
- [ ] New staging Supabase project. `supabase link --project-ref <staging-ref>`, then `supabase db push`.
      Expected: 0001 to 0016 apply; no `SECURITY GUARD` or `unexpected definition` error.
- [ ] SQL editor: `select has_function_privilege('authenticated','public.record_handover(text,uuid,uuid,date,date,date,numeric,numeric,text,text)','execute');`
      Expected: `false`.
- [ ] Run the two queries in DEPLOYMENT.md step 7. Expected: no rows.

## B. Auth, environment variables, deploy
- [ ] Authentication: "Allow new users to sign up" **off**; minimum password length 10; Site URL = staging app URL; rate limits on.
- [ ] Run the signup probe in DEPLOYMENT.md step 5. Expected: `signup_disabled`, and no new user in the Users list.
- [ ] Variables: `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY` (server only),
      `RESEND_API_KEY`, `EMAIL_FROM` (verified domain), `APP_URL` (exact staging HTTPS URL). All must point at **staging**.
- [ ] Deploy (Vercel: import the repository, framework Next.js, Node 20 or later). Expected: build succeeds; `/login` loads over HTTPS.
- [ ] Set the function region near the database. Expected: pages load without multi-second delays.
- [ ] Create the owner (DEPLOYMENT.md step 4) and log in. Expected: dashboard.
- [ ] Enter a wrong password once, then `select count(*) from rate_limits;`. Expected: at least 1.

## C. Owner to salesperson, on a real phone (mobile data, not only Wi-Fi)
- [ ] Owner creates a route and two bills of ₹500. Expected: both listed with ₹500 balance.
- [ ] Owner invites a salesperson. Expected: email arrives; its link opens on the phone and sets a password.
- [ ] Open the same link again. Expected: "Invitation unavailable".
- [ ] Owner assigns both bills. Expected: the phone shows both under My routes.
- [ ] Salesperson submits ₹200 cash on one. Expected: shown as pending; owner's balance still ₹500.
- [ ] Owner verifies. Expected: balance ₹300; dashboard and route sheet agree.
- [ ] Salesperson records a handover of ₹200; tap the button twice quickly. Expected: exactly one handover.
- [ ] Turn on flight mode, submit a collection, turn it off, submit again. Expected: one submission, not two.
- [ ] Owner collects ₹500 on the second bill. Expected: it moves to Archive.
- [ ] Owner reverses that payment. Expected: bill active again with ₹500 balance but **not** assigned to the salesperson.
      Reassign it; it reappears on the phone. (This is existing behaviour, not new in 1.2.)
- [ ] With more than one page of bills, tap Next and Back 20 times. Expected: every tap changes the page.
- [ ] Owner deactivates the salesperson. Expected: the phone's next page shows no access.

## D. Large route print
- [ ] On staging only, create a test route with your realistic maximum number of bills. In the SQL editor (fill the three ids):
      `insert into bills(business_id,bill_number,series_prefix,amount,bill_date,created_by,route_id) select '<business>','T-'||g,'T-',100,current_date-(g%400),'<owner user>','<route>' from generate_series(1,11315) g;`
- [ ] Open the route, "Print all". Expected: it opens; the last row number and the total count equal 11,315; the footer total is ₹11,31,500.
- [ ] Host function log for that request. Expected: status 200, no `route_sheet_error`, `print_incomplete` or
      `FUNCTION_RESPONSE_PAYLOAD_TOO_LARGE`. Note the duration: ______  size (browser Network tab): ______
- [ ] Print preview on the computer you will really use. Expected: the preview finishes. Print the first and last pages on paper.
- [ ] Log in as a salesperson with assigned bills and use Print all. Expected: only their own bills.

## E. Backup and restore
Free Supabase projects have no scheduled backups. Use a paid plan for real data, and keep your own dumps.
- [ ] `supabase db dump --db-url "$STAGING_URL" -f roles.sql --role-only`
- [ ] `supabase db dump --db-url "$STAGING_URL" -f schema.sql`
- [ ] `supabase db dump --db-url "$STAGING_URL" -f data.sql --use-copy --data-only`
- [ ] Restore into a **second empty** project:
      `psql --single-transaction -v ON_ERROR_STOP=1 -f roles.sql -f schema.sql -c 'SET session_replication_role = replica' -f data.sql "$RESTORE_URL"`
      Expected: no errors. (If it fails, stop and keep the output; do not skip statements.)
- [ ] Compare in both: `select count(*), sum(amount) from bills;` and the same for `payments`. Expected: identical.
- [ ] Repeat **all of section A's permission checks** on the restored project: a restore can re-grant function permissions.
      Expected: same results. If `record_handover` is executable again, re-run `0015_revoke_record_handover.sql`.
- [ ] Point a test deployment at it and log in as owner and salesperson. Expected: both work.

## F. Rollback
- [ ] Redeploy the 1.1 build on staging, leaving the database as it is. Expected: login, a collection and a handover work.
      (1.1 brings back the print-consistency flaw and the page stalls, so use it only briefly.)
- [ ] Redeploy 1.2. Expected: everything in section C still works.
- [ ] Only if you must go back to 1.0: run
      `grant execute on function public.record_handover(text,uuid,uuid,date,date,date,numeric,numeric,text,text) to authenticated;`
      first, or handovers will fail. This reopens the bypass; re-run 0015 afterwards.
- [ ] Never restore an old dump over live data: later payments would be lost.

Confirmed by: ____________  Date: ________  Host and plan: ________________

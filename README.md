# Collection

Bill collection tracker for a business owner. Next.js 14 (App Router), TypeScript strict, Tailwind, Supabase (Postgres, Auth, RLS).

## Setup
1. Create a Supabase project. Run, in order, in the SQL editor (or `supabase db push`): `0001_init.sql`, `0002_security_hardening.sql`, `0003_salesperson_workflow.sql`. Each file is applied exactly once; do not re-run `0003` (it is not idempotent).
2. **Authentication settings (manual; they cannot be done from SQL and are NOT enforced by this repo):**
   - Supabase Dashboard > Authentication > Sign In / Providers (or "Providers" > Email) > turn **off "Allow new users to sign up"**. Salespeople are created only through owner invitations; the server uses the admin API (`auth.admin.createUser`), which still works with public signup disabled.
   - **Verify it** after deploying (replace the placeholders): `curl -s -X POST "$SUPABASE_URL/auth/v1/signup" -H "apikey: $ANON_KEY" -H "Content-Type: application/json" -d '{"email":"probe@example.com","password":"Probe-pass-123"}'` must return an error such as `signup_disabled`, and no user may appear in Authentication > Users.
   - Keep "Confirm email" as you prefer; invited users are created with their email already confirmed.
   - Why this matters: if public signup were enabled, anyone could pre-register an invitee's email. Since 0004 the server never resets, deletes or links such an account (see "Invitation security"), but the invitee would be blocked until an admin removes the stray user.
3. Create the owner in Authentication > Users, then run:
   ```sql
   insert into business_profiles(name) values ('My Business') returning id;
   insert into profiles(user_id, business_id, role) values ('<auth user id>', '<business id>', 'owner');
   ```
4. `cp .env.example .env.local` and fill it in. `SUPABASE_SERVICE_ROLE_KEY` is **server-only** (never `NEXT_PUBLIC_`). For invitation e-mail set `RESEND_API_KEY`, `EMAIL_FROM` (a verified sender) and `APP_URL`.
5. `npm install && npm run dev`
6. Checks: `npm test`, `npm run typecheck`, `npm run lint`, `npm run build`.

### Database tests (real PostgreSQL, stubbed Supabase Auth)
Needs a local PostgreSQL 14+ superuser connection (never point at real data; the runner drops/recreates its own test databases):
```bash
export PGHOST=localhost PGPORT=5432 PGUSER=postgres
npm run test:sql            # migrations + SQL/RLS/authorization suites  (supabase/tests/sql/*.sql)
npm run test:concurrency    # parallel-session race tests (run after test:sql)
bash supabase/tests/migrate_legacy.sh   # builds a 0001+0002 database with legacy data, applies 0003, checks the transformation
```
`supabase/tests/stub_supabase.sql` stands in for Supabase (`auth.users`, `auth.uid()`, roles `anon`/`authenticated`/`service_role`). It is not real Supabase: no GoTrue, no PostgREST, no Supabase default privileges or statement timeouts.

## Migration 0004 (P0 remediation)
Apply `0004_p0_remediation.sql` after `0003` (once; it is not idempotent and has no rollback). It contains, in order: lock-mode fixes (F-01), net-of-reversal salesperson reporting (F-02), handover snapshot membership (`handover_items`) with confirmation-time reversal accounting (F-03), invitation claim/provenance functions (F-06) and an end-of-migration guard that aborts the migration if any public function is executable by PUBLIC/anon. Dev-data backfill: existing non-draft handovers get a membership list reconstructed from timestamps (approximate for handovers created before this migration; tested on a database with real 0003-era data).

**Lock order (F-01).** Salesperson row (`FOR SHARE` / `FOR NO KEY UPDATE`) -> bill (`FOR UPDATE`) -> submission / payment (`FOR NO KEY UPDATE` for payments) -> handover rows (`FOR NO KEY UPDATE`). `FOR NO KEY UPDATE` is compatible with the `FOR KEY SHARE` locks that child-table INSERTs take on their parent rows, which removed the cycle between payment inserts and deactivation. Never take `FOR UPDATE` on `salespersons`, `payments` or `cash_handovers` rows.

**Invitation security (F-06).** 1) `claim_invitation` gives one request an exclusive, 2-minute claim (nonce) under the invitation row lock. 2) The server creates the Auth user with `app_metadata.collection_invitation = <invitation id>` (clients cannot write `app_metadata`). 3) `accept_invitation` requires the live nonce **and** that provenance marker, so an account the invitation flow did not create can never be linked. 4) An existing Auth user is reused (password reset) only if it carries this invitation's marker and has never signed in; any other existing account is refused: not reset, not deleted, not linked. 5) Failure compensation deletes only the user this attempt created, only if still marked and profile-less, and never after losing the claim. **Remediation for a refused (stray) account:** the invitee sees "an account with this email already exists"; an admin deletes the stray user in Supabase > Authentication > Users (safe only if that user has no profile; check `select * from profiles where user_id = '<id>'` returns nothing), then the owner presses Resend.

## Migration 0003 and development data
`0003_salesperson_workflow.sql` is additive. It maps development data deterministically: returned assignment items become `released/returned`; open items on already-paid bills become `closed/paid`; legacy handovers become `confirmed` (resolved) or `disputed` (open) with their amounts kept; owner profiles stay owners. Legacy `smoke.sql` was replaced by the new suites (its API, `record_collection` returning an int and `record_handover` with six numeric arguments, no longer exists by design). There is no destructive reset in the app. If a development database is incompatible for any other reason, create a fresh Supabase project and run the three migrations in order.

## Design notes
- Balances, paid status, paid date, archive flag and retention date are derived in the `bill_balances` view from the `payments` ledger. No stored balance.
- Payments and reversals are insert-only rows; update/delete is revoked. A reversal restores an archived bill automatically and is audited.
- `record_collection`, `reverse_payment`, `assign_bills`, `create_bill` run as single transactions with row locks. Overpayment is rejected; an idempotency key makes retries safe.
- Series counter rule: after saving a number the series continues at saved+1 (even if lower than before). Suggestions skip existing numbers. The counter only advances inside the same transaction that inserts the bill.
- Retention defaults to 24 months (minimum 24) and is display-only; nothing is purged.

## Roles and security model
- **Owner** and **salesperson** profiles (`profiles.role`). A salesperson profile must reference a salesperson record of the *same business* (composite FK + CHECK); role, business and salesperson id are frozen by a trigger and users have no UPDATE grant on `profiles`.
- **Fail closed.** `current_business_id()` returns a business only for an *active owner*, so every owner policy and function stays owner-only. Salesperson access uses `current_sp_id()` / `current_sp_business_id()` (active profile **and** active salesperson record). Deactivation takes effect on the very next database call, regardless of JWT lifetime; the Auth user is also banned as defence in depth.
- Salespeople have **no table access** except their own profile and own salesperson row, plus read-only route metadata for their own business. Bill data is through `sp_*` SECURITY DEFINER functions that derive identity from the session and return only safe columns (no bill notes).
- All writes go through SECURITY DEFINER functions with pinned `search_path`, no PUBLIC/anon execute, explicit role/business/state checks and row locks. Internal helpers are not executable by clients. `payments` and `audit_logs` reject UPDATE/DELETE even for a superuser session (trigger). Workflow history tables reject DELETE.
- App guards: `requireOwner()` / `requireSalesperson()` in every page, server action and the export route. Middleware only checks authentication.
- Invitations: 256-bit random token, only its SHA-256 is stored, 7-day expiry, single use (row-locked acceptance), resend revokes the previous link, revoke/deactivate invalidate pending links. Acceptance = service-role Auth user creation + one database transaction; failures after user creation delete the new Auth user, and an orphan Auth user without a profile has no access and is reused on retry.

## Financial lifecycle
- `payments` is the **verified** insert-only ledger; balances come only from it (`bill_balances`).
- Salesperson collections are `collection_submissions` (pending / verified / rejected), one bill per submission, with a per-salesperson idempotency key (same request returns the original; a different request on the same key is an explicit conflict). **Pending submissions reserve balance** (`available = balance - pending`), enforced under a bill row lock.
- Owner **verify** (bill lock, then submission lock): inserts exactly one ledger row, marks the submission verified, and if the verified balance reaches zero closes the assignment item (`paid`) and the bill enters the archive. Pending or rejected submissions never archive a bill. Owner-entered collections (multi-bill screen) are verified immediately and are idempotent with an explicit duplicate result.
- Corrections are only for pending submissions; approval applies the new values to the still-pending submission (original values kept on the request and in the audit trail) and never verifies it. Verification waits for a pending correction decision.
- Returns: request pauses collection immediately; reject reactivates; approve releases the bill. Reassignment, deactivation and full payment release items with an explicit reason (`released_at`, `release_reason`).
- Reversal (owner only) keeps the original payment, restores the balance, never auto-reassigns, and creates **reconciliation items** for completed handovers that included the payment (the handover itself is never edited).
- Handovers: assignment or period (by payment date). Expected = verified + pending, shown separately for cash and digital. Owner confirms reported totals or actual amounts; any difference requires a reason and marks the handover `disputed`; only the owner resolves it.

## Screens
Owner: Dashboard, Bills (+detail), Routes (+printable route sheets), Assignments (route-aware assign / reassign), Collections (multi-bill), Verification (collections, corrections, returns), Handovers (+reconciliation), Salespeople (invite / resend / revoke / deactivate), Reports, Paid Bills Archive.
Salesperson (`/my`): dashboard with assigned bills, route list and route sheets, one-bill payment form, pending items, collection history with correction requests, handover history.

## Assumptions
- Series are identified by prefix including its separator ("INV " and "INV-" differ). After saving a number the series continues at saved+1; suggestions skip existing numbers.
- A payment may not be dated before its bill date or in the future (IST).
- An owner-entered payment can exceed the unreserved balance (owner authority); a pending submission that would then overpay fails verification and must be rejected.

## Deployment checklist (updated)
1. Staging Supabase project; run `0001`..`0009` once, in order, as the `postgres` role. Confirm the security guards in `0004` and `0009` did not abort.
2. Disable public signup and run the signup probe above.
3. Run these as `anon` and `authenticated` against staging and compare with expectations: functions executable (`select proname from pg_proc p where pronamespace='public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')` must be empty), tables readable, and every RLS/SQL assertion in `supabase/tests/sql` adapted to the staging JWT role.
4. Verify on real GoTrue: (a) `createUser` with `app_metadata` stores `raw_app_meta_data.collection_invitation`; (b) `find_auth_user` can read `auth.users.raw_app_meta_data` and `last_sign_in_at`; (c) a pre-registered unconfirmed user for an invited email is refused and untouched; (d) two parallel acceptances yield one account; (e) after deactivation the old session cannot read data (database) and cannot refresh (ban).
5. Run the concurrency and stress tools against a staging **copy** (not production): `supabase/tests/concurrency.sh`, `supabase/tests/stress.py` (requires `psycopg2`).
6. Check `statement_timeout`/pooler mode (transaction pooling is safe: no function relies on session state; advisory locks are transaction-scoped).
7. Resend: verified sender domain, `APP_URL`, send/resend/failure behaviour. Upgrade Next.js (open `npm audit` advisories; P1).

## Verification status
See the final report delivered with this change for exactly which commands were run and their results. Not testable here: real Supabase (GoTrue, PostgREST, default privileges, JWT/ban behaviour), real e-mail delivery, browser UI flows.

## Known limitations
- Reports filter by salesperson and date range only (not by payment method / verification status / assignment). Handovers filter by status.
- There is no dedicated per-salesperson drill-down page; use Reports, Verification and Handovers.
- A submission rejected after a handover recorded it as pending does not create a reconciliation item (only reversals do).
- Checkbox selection on Assignments remains page-local; “select all matching” can include up to 500 filtered bills in one handout.
- Server-action errors on owner forms show Next.js's error page rather than an inline message.
- No Excel/ZIP export, settings screen for series/retention, or overdue alerts.
- Assignment references are `A-<date>-<6 random hex>`; with thousands of assignments per business per day a collision raises a raw unique-violation (pre-existing; observed once in ~18k stress operations).
- Real GoTrue behaviour for the invitation flow (marker persistence, password reset, ban/session semantics) is designed from its documented API but **not tested**; see the checklist.
- A submission rejected after a handover recorded it as pending still does not generate a reconciliation item (only reversals do).

## Migration 0005 and audit remediation
See `AUDIT.md`. Apply `0005_audit_hardening.sql` after 0004 (it is a single transaction). New tests: `supabase/tests/sql/60_audit_hardening.sql`,
`supabase/tests/concurrency_audit.sh`, `tests/errors.test.ts`, `tests/validate.test.ts`, `tests/actionState.test.ts`.
Server actions return `ActionState` (never throw); render forms with `components/ActionForm`.

## Weekly routes (migration 0009)

Apply `supabase/migrations/0009_routes.sql` after `0008_handover_checks_batch.sql`. Routes are business-scoped weekly visits (`visit_weekday` uses ISO weekdays: Monday=1 … Sunday=7). New bills require an active route through `create_bill`; the database keeps `bills.route_id` nullable so pre-existing / legacy bills remain in the **No route** bucket. A route can be deactivated without moving its existing bills; inactive routes cannot receive new bills or route assignments. A route with any bill reference cannot be deleted.

Route writes are available only through the owner RPCs `create_route`, `update_route`, `delete_route`, `set_bill_route`, and `assign_bills_to_route` (maximum 500 bill IDs per bulk call). Salespeople can read route metadata for their own business; their bill RPC continues to return only their currently assigned bills and now appends route metadata. `route_summary()` is a `SECURITY INVOKER` summary over `bill_balances`; it returns text money values for exact `fromDb` parsing.

Owner screens: `/routes`, `/routes/[id]`, `/routes/none`; salesperson screens: `/my/routes`, `/my/routes/[id]`. Bills support route filtering and bulk route assignment. The assignment handout supports route filtering, including the currently assigned list, and server-side selection of up to 500 matching unassigned bills.

Route-sheet outstanding and archive status use the existing `bill_balances` definitions without a second balance calculation: `collected` is the net verified ledger, `balance = amount - collected`, and `is_archived` is true when the verified balance is zero or below. Route sheets list only non-archived bills with positive balance; pending submissions are shown separately and do not reduce the verified balance. If a route sheet exceeds 1,000 rows, it shows a visible truncation banner rather than silently presenting a complete-looking sheet.

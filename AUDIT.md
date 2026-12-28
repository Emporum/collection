# Repository audit (v4-p0 → 0005)

Method: read every server action, page, component and lib file; extracted every live SQL function definition from the migrated database
and checked privileges, lock order and error codes empirically (not only by reading); reproduced each database finding with a failing
test before fixing it. Baseline before any change: typecheck, lint, 47 unit tests, 471 SQL assertions and 52 concurrency checks all green.

## Findings

| ID | Sev | Finding | Fix |
|----|-----|---------|-----|
| A-01 | High | ~25 form server actions `throw`; there was no `error.tsx`/`global-error.tsx`/`not-found.tsx`. Any validation or business error (overpayment, double click on Verify, duplicate) replaced the whole page with Next's error screen (message redacted in production) and lost the form. | Actions return `ActionState`; `ActionForm` shows it inline and blocks double submits; error boundaries added. |
| A-02 | High | **Deadlock.** `accept_invitation` locked invitation→salesperson; `create_invitation` (resend) and `deactivate_salesperson` lock salesperson→invitation. Reproduced: 3/3 rounds deadlocked with the real functions. Existing suites never exercised it. | `0005`: accept locks salesperson→invitation, re-validates under both locks. `concurrency_audit.sh`. |
| A-03 | Med | Owner role could `SELECT token_hash, claim_nonce` of invitations. Not directly exploitable (consumers are service_role-only) but secret material the UI never needs. | `0005`: column allow-list; tests. |
| A-04 | Med | `TRUNCATE ... CASCADE` bypassed the row-level immutability triggers (reproduced on `payments`, `audit_logs`); `service_role` (the key the server holds) had INSERT/UPDATE/DELETE/TRUNCATE on ledger tables. | `0005`: BEFORE TRUNCATE triggers; DML/TRUNCATE revoked from API roles. |
| A-05 | Med | Pages discarded query errors: a failed query rendered "No bills match" or **₹0** dashboard totals as fact. | `QueryError` banner; dashboard figures show "—" when any source failed. |
| A-06 | Med | Assignments history pager rewrote the `page` key, so "Next" paged the unassigned-bills list instead. | `Pager pageParam`. |
| A-07 | Med | 31 of 62 database error codes had no message (generic text); substring matching reported `DUPLICATE_BILL_IN_REQUEST` as "bill number exists". | Exact-token lookup, full table, and a unit test that parses every migration. |
| A-08 | Low | Object-input actions (`recordCollection`, `submitCollection`, `addBill`) trusted browser input (`i.amount.trim()` on a non-string throws). | zod schemas; client `try/catch`. |
| A-09 | Low | Authenticated user without a profile was sent to /login (silent loop). Invite accept had no pending guard (second click → "busy"). Invite created an orphan salesperson when the email was bad. Invalid UUID/date query params produced silent empty pages / 500 on export. `parseRupees` lost precision above 2^53 paise. | `getSession`, `ActionForm`, email checked first, `validate.ts`, safe-integer guard. |

## Reviewed, not changed (with reason)
* No `PUBLIC`/`anon` EXECUTE anywhere (verified against a stub that mirrors Supabase default privileges, so the check is not vacuous); all SECURITY DEFINER functions pin `search_path`; RLS on every table; `bill_balances` is `security_invoker`.
* Lock modes: `verify/reject/decide_correction/request_correction` take `FOR UPDATE` on `collection_submissions`; the stated rule says `FOR NO KEY UPDATE`. No cycle or blocked path demonstrated, so left alone rather than rewriting four financial functions on a style deviation. Recommended follow-up with its own concurrency test.
* ~31 `any` usages remain, all on Supabase RPC result rows (no generated DB types). Follow-up: `supabase gen types`.
* `handovers` page issues one RPC per submitted handover (≤20 per page): perf only.
* Earlier migrations are not wrapped in transactions; `0005` is. Under plain `psql -f` a failure in 0001–0004 can leave partial state.

## Not verified here
No Supabase Auth/PostgREST stack was available: login, the invitation flow against real GoTrue, e-mail delivery and browser behaviour of `ActionForm` were not exercised end-to-end. Run the verification plan against a staging project.

## Routes (migration 0009)

`0009_routes.sql` adds business-scoped weekly routes, the nullable `bills.route_id` composite FK/index, and appends `route_id` to `bill_balances` without reordering existing columns. `routes` has RLS read access for the caller's own business and no direct API write privileges. Owner-only SECURITY DEFINER RPCs (`create_route`, `update_route`, `delete_route`, `set_bill_route`, `assign_bills_to_route`) pin `search_path`, are explicitly revoked from PUBLIC/anon, and audit route and bill-route changes with previous/new values. `route_summary()` is SECURITY INVOKER. `create_bill` is recreated with a required active same-business route parameter; the old seven-argument signature is dropped. `sp_my_bills` is dropped/recreated with appended route metadata while retaining its assigned-bill scope and security attributes.

Route-sheet unpaid/archive semantics deliberately reuse `bill_balances`: only rows with `is_archived=false` and `balance>0` appear; verified collected and outstanding remain the ledger-derived values. Pending submissions are shown separately, matching the bill-detail screen and not reducing the verified balance. Legacy bills remain nullable / No route. No existing financial workflow or authorization rule is intentionally widened.

## Release 1.1 (migrations 0013, 0014)
- Fixed: route sheets hid the bill list above 10,000 bills.
- Fixed: a retried handover could create a second record from the app.
- Fixed during work: Chromium failed to print 11,315 bills from the hydrated page; the print view is now static HTML.
- Open: direct calls to `record_handover` bypass the key (see RELEASE.md).

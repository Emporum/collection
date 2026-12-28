# Collection Production Candidate 1.2

**Verdict: NOT READY.** Outstanding: (1) the owner has not run and confirmed `STAGING.md`; (2) the host is not confirmed, so
print size and time are not checked against its real limits. All code items pass on a local stack (PostgreSQL 16,
Supabase Auth 2.200.0, PostgREST 14.18 with a 1,000-row cap, Chromium), not on hosted services.

## Changes
- `0015`: clients can no longer call `record_handover` (no idempotency key); `record_handover_once` still works.
- `0016`: "Print all" reads the sheet in one database snapshot. 1.1 read 1,000-bill chunks and compared only count and sums;
  it accepted a sheet missing one unpaid bill and listing one paid bill (reproduced).
- Removed all `loading.tsx` files and the unused skeleton components. With them, some next-page clicks never arrived
  (upstream: vercel/next.js#86151). Visible change: no loading placeholders between screens.
- Previously silent print, export, sheet, email, login, invitation and session errors now log an event name and code.

## Tests (fresh clone, code at commit f299164; later commits change documentation only)
| Command | Result |
|---|---|
| npm ci | pass |
| typecheck, lint | pass |
| npm test | 85/85 |
| test:sql | 727 assertions, all pass |
| test:concurrency | 71/71 (includes 7 new print and paging checks) |
| test:sql:upgrade, migrate_legacy.sh | pass |
| stress.py (40 s, 8 workers) | 0 invariant failures |
| build, npm audit | pass, 0 vulnerabilities |
| Browser acceptance (`acceptance.py`) | 71/71 |
| Browser next-page clicks (`navigation.py`) | 120 of 120 arrived |

The two browser scripts were run as separate steps against one production build, not through a single `npm run test:e2e`,
because of the test machine's command time limit. Stress ran at commit 01511cf (same application code and migrations).

Forced database, email and backend failures logged only event names and codes; a scan of those logs found no keys, tokens,
passwords, e-mail addresses, names, bill numbers or invitation links.

## Concurrency
- Print sheet, owner and salesperson: consistent in every read during creates, route moves, payments, reversals and pending changes.
- Screen paging: bill date and number cannot be changed by the app, so a bill that stays on the list cannot move between pages.
  Tested with concurrent writes: no duplicates or skips. A bill added with an older date during a walk appears only when you
  go back or reload, and page totals describe the moment each page was loaded.

## Page stalls (local, headless Chromium)
| Screen | 1.1 | without `loading.tsx` |
|---|---|---|
| Owner route sheet | 2 of 39 | 0 of 35 |
| Bills | 3 of 43 | 0 of 44 |
| Salesperson `/my` | 6 of 34 | 0 of 47 |

The trigger was isolated; the exact defect inside Next.js/React was not. Link prefetch was ruled out as the cause.

## Print all (local)
| Sheet | Response | Server time | Headless Chromium PDF |
|---|---|---|---|
| Owner, 11,315 bills | 1.39 MB | 2.4 to 3.2 s | pass |
| Salesperson, 11,315 bills | 1.25 MB | 0.6 to 1.1 s | pass |
| Owner, 30,000 bills | 4.39 MB | 1.3 to 1.7 s | **fail** |

Vercel (if used) limits a non-streamed function response to 4.5 MB; 30,000 bills is at that edge and longer names could exceed it.
Supabase's default statement timeout for signed-in users is 8 s; local database time was about 1.2 s or less, on different hardware.
Do not rely on printing 30,000 bills in one document.

## Remaining risks
- Nothing has run on hosted Supabase, a real host, a real phone or a printer. Email delivery and restore are untested.
- A reversed payment reopens the bill without reassigning it to the salesperson (unchanged behaviour).
- Host access logs record URLs, which include `/invite/<token>` and bill numbers used in searches and page cursors.

---

# Collection Production Candidate 1.1

Verdict: **READY AFTER DOCUMENTED DEPLOYMENT CONFIGURATION** (DEPLOYMENT.md, including migrations 0013 and 0014 and the manual Auth settings).

## Changes
- **Route sheets have no bill ceiling.** `owner_route_sheet_page` / `sp_route_sheet_page` page by keyset `(bill_date, bill_number, bill_id)`, 500 bills per screen. "Print all" (`/routes/[id]/print`, `/my/routes/[id]/print`) is a static HTML page loaded in 1,000-bill chunks. It is shown only if row count and four money sums equal separately computed totals (3 attempts, then an error).
- **Handovers are idempotent.** The browser keeps one key per submission until confirmed. `record_handover_once` allows one handover per key per business; a different payload on a used key fails with `HANDOVER_KEY_CONFLICT`.

## Database objects
- 0013: functions `owner_route_sheet_page`, `sp_route_sheet_page` (EXECUTE: authenticated only; pinned search_path). No new index: `bills_biz_route_idx` / `bills_biz_date_idx` are used, and a trial composite index gave no measurable gain while changing the bill-search plan.
- 0014: columns `cash_handovers.idempotency_key`, `request_hash`; constraint `cash_handovers_idem_chk`; unique index `cash_handovers_idem_uk`; function `record_handover_once`.

## Tests (fresh clone of commit a46a4d4)
| Command | Result |
|---|---|
| npm ci | pass |
| typecheck, lint | pass |
| npm test | 83/83 |
| test:sql | 713 assertions, all pass |
| test:concurrency | 64/64 |
| test:sql:upgrade | pass, data unchanged |
| build | pass |
| npm audit | 0 vulnerabilities |
| test:e2e (browser) | 70/70, including the 18-step owner/salesperson workflow |

## Route-sheet stress (11,315 bills, 40 dates)
- SQL: 12 chunks of 1,000 (and 23 of 500): 0 duplicates, 0 missing, strictly oldest first; amount, collected, balance and pending equal base-table sums.
- Isolation: salespeople saw exactly their 3,000 and 2,000 assigned bills; another business saw none; anon refused.
- Browser: 23 screen pages; print view identical in content and order; PDF generated (headless Chromium).
- Timings (local PostgreSQL 16, warm): owner first page with totals 90 ms (131 ms first call); 1,000-bill chunk 18 ms; salesperson (3,000 bills) 25 ms; print view load 2.5 s in the browser.
- Plans: owner pages use `bills_biz_date_idx` with an incremental sort and `payments_bill_idx` per bill; the totals query scans the business's bills and probes payments and assignment items by index.

## Handover tests
Retry returns the original id with no new audit row; 15 rounds of 8 simultaneous duplicates created one row each; differing payloads conflict; another business cannot replay (and may reuse the key); salesperson and anon refused; retry after a lost response (database level, browser, browser after reload) did not duplicate.

## Remaining risks
- `record_handover` (0004) is still executable by a signed-in owner and has no key. Kept so the deployed 1.0 app and existing tests work. Revoke it in a later migration after 1.1 is live.
- Keyset paging was not tested with writes happening during a walk. A bill whose date is edited mid-walk could be seen twice or missed on screen.
- The print check compares count and sums, not every row.
- Printing was not tried on a physical printer or other browsers; nothing above 11,315 bills was tested.
- One browser run in the working copy timed out while paging; it did not recur and its cause is unknown.
- The 1.0 RPCs `owner_route_sheet` / `sp_route_sheet` remain (with their ceiling) for the old app; 1.1 does not call them.
- Two browser assertions changed: "all 1,300 rows on screen" is now "500 on screen, 1,300 in the print view".

---

# Collection Production Candidate 1.0

**Verdict: READY AFTER DOCUMENTED DEPLOYMENT CONFIGURATION** (see DEPLOYMENT.md). Validated on a local stack
(PostgreSQL 16, Supabase Auth v2.200.0, PostgREST 14.18 with a 1,000-row cap, Chromium); **not** on hosted Supabase or a real host.

## Found and fixed
| Area | Problem | Fix |
|---|---|---|
| Route sheets | Owner and salesperson sheets stopped at 1,000 bills | One-call sheet functions with complete totals |
| Salesperson routes | Counts and outstanding summed from a capped response | `sp_route_summary()` |
| Salesperson bills | Bills past 1,000 could not be seen or collected | Paged list; collect page asks for the one bill |
| Dashboard | "Collected today" summed from at most 1,000 payments | `owner_payments_net()` |
| Salespeople | Active-bill counts capped | `owner_open_item_counts()` |
| Inactive route | Saving an unchanged route failed | Database no-op; other moves to inactive routes still refused |
| Pagination | Sorting without a tiebreaker could repeat or skip rows | Total ordering |
| Lists | Verification, history, reconciliation, assigned bills silently cut | Counts, paging, notices |
| Errors | Failed queries could show 0 or "none" | "-" and error banner |
| Success messages | Lost when an action removed its own row (verify, resolve) | Raised by the action itself |
| CSV export | A comma or quote in a bill number could create extra (formula) cells; short server pages could truncate | Proper quoting; exact-count loop |
| Dependencies | Critical advisories in Next 14; advisories in zod and postcss | Next 15.5.31, React 19, zod 4.6.6; `npm audit` clean |
| Regression from that upgrade | React 19 cleared forms after a failed save (payment method could revert to Cash) | Resets prevented; covered by the browser run |
| Sessions and headers | Cookie readable by scripts, not marked Secure; few headers | HttpOnly, Secure, CSP framing rules, HSTS, image optimizer off |
| Abuse | No app-level limit on login or invitations; unbounded text | Rate limits; 1,000-character constraints |
| References | 6-hex assignment suffix had collided in stress testing | 12 hex |
| Performance | Missing indexes on assignment, payment-date and queue lookups | Added |
| UX | Release, reassign, revoke, reverse lacked a confirmation dialog; phone route sheet needed sideways scrolling | Dialogs; phone cards |

The existing From/To bill date filter already gives an exact single day (From = To), so it was kept.

**Database:** `0010` (`owner_route_sheet`, `sp_route_sheet`, `sp_route_summary`, `set_bill_route`), `0011` (`rate_limits`, `consume_rate_limit`,
`reset_rate_limit`, `*_len_chk` constraints, longer references), `0012` (two aggregate functions, six indexes). Historical migrations unchanged.

**Behaviour changes:** login is limited to 10 attempts per email+address per 15 minutes; invitations to 30 per business per hour; Node 20.9+ required.

## Tests
| Gate | Result | Evidence |
|---|---|---|
| `npm ci` | Pass | fresh clone |
| Typecheck | Pass | `tsc --noEmit`, no errors |
| Lint | Pass | no errors (`next lint` prints a deprecation notice) |
| Unit tests | Pass | 78 of 78 |
| SQL tests | Pass | 690 assertions, includes the 18-step acceptance scenario |
| Concurrency tests | Pass | 59 of 59 |
| Upgrade tests | Pass | v10 data unchanged after 0010–0012; legacy 0002→later script also passes |
| Production build | Pass | `next build` |
| `npm audit` | Pass | 0 vulnerabilities |
| End-to-end workflow | Pass | 62 of 62 browser checks, real Auth and PostgREST, 1,300-row cases |

The SQL, concurrency and upgrade gates ran on the commit before a final one-line change to `src/app/error.tsx`; the other gates ran after it.

At 20,000 bills (11,315 open): dashboard totals and route summary about 210 ms, bills page 17 ms, one route sheet 5 ms (local machine, database time).

## Remaining risks and manual actions
- Hosted Supabase, the real host, and Resend email delivery are untested. Run DEPLOYMENT.md steps 7–8 on staging.
- Backup restore has not been rehearsed.
- `record_handover` has no idempotency key: after a lost network response, check before recording again (the payment ledger is unaffected).
- The login limit fails open if the service key or database is unavailable, and does not cover direct calls to Supabase Auth.
- The CSP restricts framing, form targets and plugins, not scripts.
- A salesperson's handover, correction and return lists show the latest 100 (existing database limit). Name pickers show up to 1,000 salespeople or routes; the handover assignment picker 500 (open ones first).
- A route sheet above 10,000 bills shows totals but no list.
- The new text-length constraints are `NOT VALID`: old rows are not re-checked, and editing an old row with over 1,000 characters would be refused.
- `next lint` is deprecated and must be replaced before Next 16.

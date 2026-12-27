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

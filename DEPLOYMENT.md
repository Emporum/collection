# Deploying Collection Production Candidate 1.2

Do every step on a **staging** project first (checklist: `STAGING.md`), then repeat on production.

## 1. Supabase project
1. Create a project (region close to your users, e.g. Mumbai). Use a long, unique database password.
2. Choose a plan with daily backups (see step 9). Do not keep real business data on a project that has none.

## 2. Environment variables
| Name | Where it is visible | Value |
|---|---|---|
| `NEXT_PUBLIC_SUPABASE_URL` | browser | Project URL |
| `NEXT_PUBLIC_SUPABASE_ANON_KEY` | browser | anon / publishable key |
| `SUPABASE_SERVICE_ROLE_KEY` | **server only** | service_role / secret key. Needed for invitations, banning and login rate limits |
| `RESEND_API_KEY`, `EMAIL_FROM` | server only | Resend key and a sender on a verified domain |
| `APP_URL` | server only | `https://your-domain` (used in invitation links) |

`NEXT_PUBLIC_*` values are fixed at **build** time; rebuild after changing them. Never commit `.env.local`.

## 3. Migrations (before deploying the app)
New project: apply `supabase/migrations/0001` … `0012` in order, once each (`supabase link` then `supabase db push`, or paste each file into the SQL editor).
Existing v10 database: back it up first (step 9), then apply only `0010`, `0011`, `0012`. They add objects and replace three functions; they change no rows. v10 keeps working against the upgraded database.
If a file stops with `SECURITY GUARD` or `unexpected definition`, its transaction has rolled back: stop and investigate, do not edit around it.

**1.1:** new project: apply `0001` … `0014`. Existing 1.0 database: back up, apply `0013` then `0014`, then deploy the app. Both are additive and change no existing rows; the 1.0 app keeps working.

### 1.2 rollout (0015, 0016)
New project: apply `0001` to `0016`.

Existing database, in **two steps** so the running app never breaks:
1. Back up. Apply any of `0013`, `0014` not yet applied, then `0016` (adds two read functions only). Deploy 1.2. Check Print all and record a handover.
2. When no 1.0 instance is running anywhere (1.1 and 1.2 are both fine), apply `0015`. Check that a handover still records.

Run these files one at a time in the SQL editor. `supabase db push` would apply `0015` together with `0016`, which breaks handover recording for a running 1.0 app.

## 4. Initial owner
Authentication → Users → Add user (tick "auto confirm"), then in the SQL editor:
```sql
with b as (insert into business_profiles(name) values ('Your Business') returning id)
insert into profiles(user_id, business_id, role) select '<auth user id>', id, 'owner' from b;
```

## 5. Authentication settings (manual; nothing in the repo enforces them)
- Turn **off** "Allow new users to sign up".
- Site URL = your app URL.
- Minimum password length 10. Keep Supabase's Auth rate limits on; consider CAPTCHA. The anon key is public, so these protect Auth even when someone bypasses the app.
- Probe: the request below must fail with `signup_disabled`, and no user may appear.
```bash
curl -s -X POST "$SUPABASE_URL/auth/v1/signup" -H "apikey: $ANON_KEY" -H "Content-Type: application/json" -d '{"email":"probe@example.com","password":"Probe-pass-12345"}'
```

## 6. Deploy the app (Vercel or any Node 20.9+ host)
Set the variables, then install with `npm ci`, build with `npm run build`, start with `npm start` (Vercel does this itself). Use HTTPS only: the session cookie is `Secure`.
The login limit identifies clients by `x-real-ip` / `x-forwarded-for`; on a self-hosted server your reverse proxy must **overwrite** these headers.

## 7. Verify permissions
In the SQL editor, this must return no rows:
```sql
select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
select relname from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r' and not relrowsecurity;
```
With a salesperson's access token, `GET $SUPABASE_URL/rest/v1/bills?select=id` must return `[]`.

## 8. Smoke test (with a test salesperson and small amounts)
1. Owner: log in, create a route, add two bills.
2. Invite a salesperson; confirm the email arrives and the link sets a password once only.
3. Assign the bills; salesperson (on a phone) opens the route and submits a part payment.
4. Owner verifies it; check the route sheet, dashboard and bill balance agree; print the sheet.
5. Owner reverses the payment; balance returns.
6. Deactivate the test salesperson; their next page load shows "no access".
7. Confirm a row appears in `rate_limits` after a failed login (proves the service key works; the limiter fails open without it).

Test entries stay in the ledger by design, so prefer running this on staging.

## 9. Backups and recovery
- Enable daily backups; consider point-in-time recovery for financial data.
- Before every migration, and weekly off-site: `pg_dump "$DATABASE_URL" -Fc -f collection-$(date +%F).dump`. Dumps contain business data: encrypt and restrict them.
- **Rehearse a restore** into a new project at least once, then compare `select count(*), sum(amount) from bills` and `payments` with production. An untested backup is not a backup.

## 10. Rolling back a release
- From 1.2 to 1.1: redeploy the old build; keep 0015 and 0016.
- From 1.2 or 1.1 to 1.0 after 0015: first grant `record_handover` back (see `STAGING.md` section F).
- From 1.1 to 1.0: redeploy the old build and keep 0013/0014 in place. The 1.0 app records handovers without duplicate protection and has the 10,000-bill route ceiling.
- Roll back the **application** only: redeploy the previous build. Migrations 0010–0012 are additive, so the database stays as it is.
- Do not drop objects, restore an old dump over live data, or delete ledger rows: payments recorded since the backup would be lost. Fix database problems with a new forward migration.
- The previous v10 app runs on Next 14, which has unpatched critical advisories. Treat rolling back to it as a short emergency measure.

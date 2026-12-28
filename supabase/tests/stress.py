#!/usr/bin/env python3
"""Randomised multi-session stress test. Usage: stress.py DBNAME SECONDS WORKERS   (needs psycopg2; fixtures from run.sh 00_setup.sql).
Counts non-business errors (deadlocks 40P01, serialization, raw constraint violations) and then checks ledger/lifecycle invariants."""
import psycopg2, random, threading, time, collections, json, sys, os
DB, SECS, WORKERS = sys.argv[1], float(sys.argv[2]), int(sys.argv[3])
DSN = f"host={os.environ.get('PGHOST','/tmp')} port={os.environ.get('PGPORT','5433')} user={os.environ.get('PGUSER','postgres')} dbname={DB}"
BIZ = "a0000000-0000-0000-0000-000000000001"; OWN = "a1000000-0000-0000-0000-000000000001"
SP = {"a2000000-0000-0000-0000-000000000001": "a3000000-0000-0000-0000-000000000001", "a2000000-0000-0000-0000-000000000002": "a3000000-0000-0000-0000-000000000002", "a2000000-0000-0000-0000-000000000003": "a3000000-0000-0000-0000-000000000003"}
U, SPID = list(SP), list(SP.values())
stats, errs, lock = collections.Counter(), collections.Counter(), threading.Lock()
def run(c, uid, sql, args=()):
    cur = c.cursor()
    try:
        cur.execute("set local role authenticated"); cur.execute("select set_config('request.jwt.claims', %s, true)", (json.dumps({"sub": uid}),))
        cur.execute(sql, args); r = cur.fetchall(); c.commit(); return "ok", r
    except psycopg2.Error as e:
        c.rollback(); return "err", (e.pgcode or "?", (e.pgerror or str(e)).split("\n")[0])
def ids(c, q):
    cur = c.cursor(); cur.execute(q); r = [x[0] for x in cur.fetchall()]; c.commit(); return r
def worker(wid, stop):
    c = psycopg2.connect(DSN); rng = random.Random(wid * 7919 + int(time.time()) % 1000)
    has_items = bool(ids(c, "select 1 from pg_class where relname='handover_items'"))
    while time.time() < stop:
        op = rng.choice(["create", "assign", "assign", "reassign", "submit", "submit", "submit", "verify", "verify", "reject", "owner_pay", "reverse", "reverse", "return_req", "return_dec", "corr_req", "corr_dec", "deact", "react", "handover", "confirm", "confirm"])
        uid, sql, args = OWN, None, ()
        try:
            if op == "create": sql, args = "select bill_id from create_bill('ST-',%s,0,%s,null,null,null,%s)", (rng.randint(1, 10**9), rng.choice([300, 500, 1000]), "a9000000-0000-0000-0000-000000000001")
            elif op == "assign":
                b = ids(c, f"select bill_id from bill_balances where balance>0 and assignment_id is null and business_id='{BIZ}' order by random() limit 1")
                if not b: continue
                sql, args = "select assign_bills(%s,array[%s]::uuid[],null)", (rng.choice(SPID), b[0])
            elif op == "reassign":
                b = ids(c, f"select bill_id from bill_balances where balance>0 and assignment_id is not null and business_id='{BIZ}' order by random() limit 1")
                if not b: continue
                sql, args = "select reassign_bill(%s,%s,'stress move')", (b[0], rng.choice(SPID))
            elif op == "submit":
                uid = rng.choice(U); b = ids(c, f"select bill_id from bill_balances where balance>0 and salesperson_id='{SP[uid]}' order by random() limit 1")
                if not b: continue
                sql, args = "select submit_collection(%s,%s,%s,null,null,null,%s)", (b[0], rng.choice([50, 100, 150, 200, 333.33]), rng.choice(["cash", "upi"]), "stress-%d-%d" % (wid, rng.randint(1, 10**9)))
            elif op in ("verify", "reject"):
                s = ids(c, "select id from collection_submissions where status='pending' order by random() limit 1")
                if not s: continue
                sql, args = ("select verify_submission(%s)", (s[0],)) if op == "verify" else ("select reject_submission(%s,'stress reject')", (s[0],))
            elif op == "owner_pay":
                b = ids(c, f"select bill_id from bill_balances where balance>0 and business_id='{BIZ}' order by random() limit 1")
                if not b: continue
                sql, args = "select record_collection(%s::jsonb,null,'cash','owner',null,null,null,%s)", (json.dumps([{"bill_id": b[0], "amount": str(rng.choice([25, 100, 250]))}]), "own-%d-%d" % (wid, rng.randint(1, 10**9)))
            elif op == "reverse":
                p = ids(c, f"select id from payments p where kind='payment' and business_id='{BIZ}' and not exists (select 1 from payments r where r.reverses_payment_id=p.id) order by random() limit 1")
                if not p: continue
                sql, args = "select reverse_payment(%s,'stress reversal')", (p[0],)
            elif op == "return_req":
                uid = rng.choice(U); b = ids(c, f"select bill_id from bill_balances where salesperson_id='{SP[uid]}' order by random() limit 1")
                if not b: continue
                sql, args = "select request_return(%s,'stress return')", (b[0],)
            elif op == "return_dec":
                r = ids(c, "select id from return_requests where status='pending' order by random() limit 1")
                if not r: continue
                sql, args = "select decide_return(%s,%s,'stress note')", (r[0], rng.random() < .5)
            elif op == "corr_req":
                uid = rng.choice(U); s = ids(c, f"select id from collection_submissions where status='pending' and salesperson_id='{SP[uid]}' order by random() limit 1")
                if not s: continue
                sql, args = "select request_correction(%s,%s,null,null,null,null,'stress corr')", (s[0], rng.choice([20, 60, 120]))
            elif op == "corr_dec":
                r = ids(c, "select id from payment_correction_requests where status='pending' order by random() limit 1")
                if not r: continue
                sql, args = "select decide_correction(%s,%s,'stress note')", (r[0], rng.random() < .6)
            elif op == "deact":
                if rng.random() < .8: continue
                sql = "select deactivate_salesperson('a3000000-0000-0000-0000-000000000003','stress')"
            elif op == "react": sql = "select reactivate_salesperson('a3000000-0000-0000-0000-000000000003')"
            elif op == "handover":
                a = ids(c, f"select id from collection_assignments where business_id='{BIZ}' order by random() limit 1")
                if not a: continue
                sql, args = "select record_handover_once(gen_random_uuid(),'assignment',%s,null,null,null,null,0,0,null)", (a[0],)
            elif op == "confirm":
                h = ids(c, f"select id from cash_handovers where status='submitted' and business_id='{BIZ}' order by random() limit 1")
                if not h: continue
                sql, args = "select confirm_handover(%s,true,null,null,'stress confirm')", (h[0],)
        except psycopg2.Error:
            c.rollback(); continue
        st, r = run(c, uid, sql, args)
        with lock:
            stats[(op, st)] += 1
            if st == "err": errs[(op, r[0], r[1][:80])] += 1
    c.close()
stop = time.time() + SECS; ts = [threading.Thread(target=worker, args=(i, stop)) for i in range(WORKERS)]
[t.start() for t in ts]; [t.join() for t in ts]
total = sum(stats.values()); ok = sum(v for (o, s), v in stats.items() if s == "ok")
print(f"OPS={total} ok={ok}")
bad = {k: v for k, v in errs.items() if k[1] != "P0001"}
print("NON_BUSINESS_ERRORS=%d" % sum(bad.values()))
for (op, code, msg), n in sorted(bad.items(), key=lambda x: -x[1]): print("  ", n, op, code, msg)
c = psycopg2.connect(DSN); cur = c.cursor()
inv = {
 "negative balance": "select count(*) from bill_balances where balance < 0",
 "collected > amount": "select count(*) from bill_balances where collected > amount",
 ">1 active item per bill": "select count(*) from (select bill_id from collection_assignment_items where released_at is null group by 1 having count(*)>1) x",
 "verified submission without exactly 1 payment": "select count(*) from collection_submissions s where s.status='verified' and (select count(*) from payments p where p.submission_id=s.id)<>1",
 "payment linked to non-verified submission": "select count(*) from payments p join collection_submissions s on s.id=p.submission_id where s.status<>'verified'",
 "reversal amount != original": "select count(*) from payments r join payments o on o.id=r.reverses_payment_id where r.amount<>o.amount",
 "paid bill still holds an active item": "select count(*) from bill_balances b join collection_assignment_items i on i.bill_id=b.bill_id and i.released_at is null where b.balance<=0",
 "active item of inactive salesperson": "select count(*) from collection_assignment_items i join collection_assignments a on a.id=i.assignment_id join salespersons s on s.id=a.salesperson_id where i.released_at is null and not s.active",
 "pending_return item without pending request": "select count(*) from collection_assignment_items i where status='pending_return' and not exists (select 1 from return_requests r where r.assignment_item_id=i.id and r.status='pending')",
 "pending request with non-pending_return item": "select count(*) from return_requests r join collection_assignment_items i on i.id=r.assignment_item_id where r.status='pending' and i.status<>'pending_return'",
 "assignment status inconsistent with its items": "select count(*) from collection_assignments a where (a.status='open' and not exists (select 1 from collection_assignment_items i where i.assignment_id=a.id and i.released_at is null)) or (a.status='closed' and exists (select 1 from collection_assignment_items i where i.assignment_id=a.id and i.released_at is null))",
 "ledger sum != bill_balances.collected": "select count(*) from bill_balances b where b.collected <> coalesce((select sum(case when kind='payment' then amount else -amount end) from payments where bill_id=b.bill_id),0)",
 "salesperson dashboard-style verified (non-reversed submissions) != ledger (submission payments, net)": "select count(*) from (select s.salesperson_id, sum(s.amount) filter (where s.status='verified' and not exists (select 1 from payments p join payments r on r.reverses_payment_id=p.id where p.submission_id=s.id)) a, (select coalesce(sum(case when p.kind='payment' then p.amount else -p.amount end),0) from payments p where p.salesperson_id=s.salesperson_id and p.submission_id is not null or (p.kind='reversal' and p.salesperson_id=s.salesperson_id and p.reverses_payment_id in (select id from payments where submission_id is not null))) l from collection_submissions s group by s.salesperson_id) q where coalesce(a,0) <> l",
}
if ids(c, "select 1 from pg_class where relname='handover_items'"):
    inv["confirmed handover with reversed members lacking a reconciliation item"] = "select count(*) from cash_handovers h where h.confirmed_at is not null and exists (select 1 from _handover_reversed(h.id) rv where not exists (select 1 from reconciliation_items ri where ri.handover_id=h.id and ri.reversal_id=rv.reversal_id))"
    inv["confirmed handover whose recorded reversal totals != membership reversals at confirmation (cash)"] = "select count(*) from cash_handovers h where h.status in ('confirmed','disputed') and h.cash_reversed > (select coalesce(sum(amount),0) from _handover_reversed(h.id) where channel='cash')"
fails = 0
for k, q in inv.items():
    cur.execute(q); n = cur.fetchone()[0]; fails += n != 0; print(f"INVARIANT {'OK ' if n == 0 else 'BAD'} {k}: {n}")
print("INVARIANT_FAILURES=%d" % fails)

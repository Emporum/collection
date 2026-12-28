#!/usr/bin/env python3
"""Screen paging and the print sheet while other sessions create, move, pay, reverse, submit and release ("archive" = paid).
Run after supabase/tests/run.sh (needs its fixtures). Uses only psql. Bills are never deleted or re-dated by the app."""
import os, subprocess, threading, json, random, time, sys, uuid
DB = os.environ.get("TEST_DB", "collection_test"); OWN = "a1000000-0000-0000-0000-000000000001"
N = 1500; fails = 0
def psql(q, role=True):
    pre = f"set role authenticated; select set_config('request.jwt.claims','{{\"sub\":\"{OWN}\"}}',false); " if role else ""
    r = subprocess.run(["psql", "-XAtq", "-v", "ON_ERROR_STOP=1", "-d", DB, "-c", pre + q], capture_output=True, text=True)
    if r.returncode: raise RuntimeError(r.stderr.strip())
    return r.stdout.strip().split("\n")[-1]
def check(name, ok, detail=""):
    global fails; fails += not ok; print(f"{'PASS' if ok else 'FAIL'}: {name} {detail}")
tag = uuid.uuid4().hex[:6]
route = psql(f"select create_route('Conc {tag}', 2::smallint)"); other = psql(f"select create_route('Other {tag}', 2::smallint)")
psql(f"select count(*) from generate_series(1,{N}) g, lateral create_bill('C{tag}-', g, 5, 10, current_date - (g % 7), null, null, '{route}')")
ids = psql(f"select string_agg(bill_id::text, ',' order by bill_number) from bill_balances where route_id='{route}'").split(",")
# Every writer transaction swaps one bill for an equal BACKDATED one. So each committed state has exactly one of each pair.
pairs, errors, stop = {}, [], threading.Event()
def swapper():
    for i, old in enumerate(ids[::3]):
        if stop.is_set(): break
        num = f"S{tag}-{i:05d}"
        how = ["pay", "move"][i % 2]
        out = (f"select record_collection(jsonb_build_array(jsonb_build_object('bill_id','{old}','amount','10')),null,'cash','o',null,null,null,'sw-{tag}-{i:05d}')"
               if how == "pay" else f"select set_bill_route('{old}','{other}')")
        try:
            psql(f"begin; {out}; select bill_id from create_bill('{num}-', 1, 1, 10, current_date - 30, null, null, '{route}'); commit")
            pairs[old] = f"{num}-1"
        except RuntimeError as e: errors.append(str(e))
def paged():
    seen, cur = [], "null,null,null"
    while True:
        p = json.loads(psql(f"select owner_route_sheet_page('{route}', {cur}, 200, false)")); b = p["bills"]; seen += b
        if not p["has_more"]: return seen
        cur = f"'{b[-1]['bill_date']}','{b[-1]['bill_number']}','{b[-1]['bill_id']}'"
w = threading.Thread(target=swapper); w.start()
sheets, walks = [], []
for i in range(30):
    sheets.append(json.loads(psql(f"select owner_route_sheet_all('{route}')")))
    if i % 3 == 0: walks.append(paged())
stop.set(); w.join()
def broken(s):   # a mixed snapshot shows both halves of a swap, or neither
    got = {b["bill_id"] for b in s["bills"]}; nums = {b["bill_number"] for b in s["bills"]}
    return sum((old in got) == (new in nums) for old, new in list(pairs.items()))
def bad_totals(s): return s["totals"]["bill_count"] != len(s["bills"]) or abs(float(s["totals"]["total_balance"]) - sum(float(b["balance"]) for b in s["bills"])) > 0.001
check("writers ran without errors", not errors, f"({len(pairs)} swaps{'; ' + errors[0] if errors else ''})")
check("writes happened during the reads", len({tuple(b['bill_id'] for b in s['bills']) for s in sheets}) > 1)
check("print sheet: every response is one consistent state", all(len(s["bills"]) == N and not broken(s) and not bad_totals(s) for s in sheets), f"({len(sheets)} reads)")
keys = [[(b["bill_date"], b["bill_number"], b["bill_id"]) for b in s] for s in walks]
check("screen paging: no duplicates, order never goes back", all(len(k) == len(set(k)) and k == sorted(k) for k in keys), f"({len(walks)} walks)")
untouched = set(ids) - set(ids[::3])
check("screen paging: no bill that stayed unpaid on the route was skipped", all(untouched <= {b['bill_id'] for b in s} for s in walks))



# Salesperson sheet under payments, reversals ("un-archive") and pending submissions. Each writer transaction moves a
# payment (or a pending submission) from one bill of a pair to the other, so every committed state has exactly one of each.
SP_USER = "a2000000-0000-0000-0000-000000000001"; SP = "a3000000-0000-0000-0000-000000000001"
def claim(u): return f"select set_config('request.jwt.claims','{{\"sub\":\"{u}\"}}',false)"
r2 = psql(f"select create_route('SpConc {tag}', 3::smallint)")
psql(f"select count(*) from generate_series(1,400) g, lateral create_bill('P{tag}-', g, 5, 10, current_date - (g % 7), null, null, '{r2}')")
b = psql(f"select string_agg(bill_id::text, ',' order by bill_number) from bill_balances where route_id='{r2}'").split(",")
psql(f"select assign_bills('{SP}', array[{','.join(repr(x) for x in b)}]::uuid[], null)")
def pay_sql(bill, key): return f"select record_collection(jsonb_build_array(jsonb_build_object('bill_id','{bill}','amount','10')),null,'cash','o',null,null,null,'{key}')"
def sub_sql(bill, key): return f"{claim(SP_USER)}; select submit_collection('{bill}', 10, 'cash', null, null, null, '{key}'); {claim(OWN)}"
paid_pairs = [(b[i], b[i+1]) for i in range(0, 100, 2)]; pend_pairs = [(b[i], b[i+1]) for i in range(100, 200, 2)]
for i, (x, _) in enumerate(paid_pairs): psql(pay_sql(x, f"init-{tag}-{i:04d}"))
for i, (x, _) in enumerate(pend_pairs): psql(f"begin; {sub_sql(x, f'pinit-{tag}-{i:04d}')}; commit")
stop2, moves, errs = threading.Event(), [0, 0], []
def paid_id(bill): return psql(f"select p.id from payments p where p.bill_id='{bill}' and p.kind='payment' and not exists (select 1 from payments r where r.reverses_payment_id=p.id)", False)
def flipper():
    for n in range(100000):
        if stop2.is_set(): break
        try:
            x, y = paid_pairs[n % 50]; a, z = (x, y) if (n // 50) % 2 == 0 else (y, x)
            # a reversal reopens the bill but leaves it unassigned (the release reason was 'paid'), so the owner reassigns it
            psql(f"begin; select reverse_payment('{paid_id(a)}','conc test'); select assign_bills('{SP}', array['{a}']::uuid[], null); {pay_sql(z, f'fl-{tag}-{n:05d}')}; commit"); moves[0] += 1
            x, y = pend_pairs[n % 50]; a, z = (x, y) if (n // 50) % 2 == 0 else (y, x)
            sid = psql(f"select id from collection_submissions where bill_id='{a}' and status='pending'", False)
            psql(f"begin; select reject_submission('{sid}','conc test'); {sub_sql(z, f'pf-{tag}-{n:05d}')}; commit"); moves[1] += 1
        except RuntimeError as e: errs.append(str(e)); break
def sp_sheet():
    return json.loads(psql(f"{claim(SP_USER)}; select sp_route_sheet_all('{r2}')"))
w = threading.Thread(target=flipper); w.start()
reads = []
for _ in range(60): reads.append(sp_sheet()); time.sleep(0.05)
stop2.set(); w.join()
def sp_ok(s):
    rows = {r["bill_id"]: r for r in s["bills"]}; t = s["totals"]
    return (all((x in rows) != (y in rows) for x, y in paid_pairs)
            and all(x in rows and y in rows and (float(rows[x]["pending"]) == 10) != (float(rows[y]["pending"]) == 10) for x, y in pend_pairs)
            and t["bill_count"] == len(rows) == 350 and float(t["total_pending"]) == 500)
check("payment/reversal and pending writers ran without errors", not errs and min(moves) > 0, f"({moves[0]} reversals, {moves[1]} pending moves{'; ' + errs[0] if errs else ''})")
check("salesperson print sheet: every response is one consistent state", all(map(sp_ok, reads)), f"({len(reads)} reads)")
print(f"concurrency_sheet: {7 - fails} passed, {fails} failed"); sys.exit(1 if fails else 0)

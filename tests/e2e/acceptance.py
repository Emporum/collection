"""Browser end-to-end acceptance run against a LOCAL Supabase-compatible stack (see README in this folder).
Never point at a real project: it creates users, bills and payments."""
import time
import os, re, json, hashlib, secrets, subprocess, urllib.request, sys
from playwright.sync_api import sync_playwright, expect

APP = os.environ.get("E2E_APP_URL", "http://localhost:3000")
API = os.environ.get("E2E_API_URL", "http://localhost:8000")
ANON, SERVICE = os.environ["ANON_KEY"], os.environ["SERVICE_KEY"]
DB = os.environ.get("E2E_DB", "collection_live")
SHOTS = os.environ.get("E2E_SHOTS", "/tmp/shots"); os.makedirs(SHOTS, exist_ok=True)
assert "localhost" in API and "localhost" in APP, "local stack only"
results = []

def check(name, cond):
    results.append((name, bool(cond))); print(("PASS " if cond else "FAIL ") + name, flush=True)

def sql(q):
    return subprocess.run(["psql", "-XAtq", "-v", "ON_ERROR_STOP=1", "-d", DB, "-c", q], check=True, capture_output=True, text=True).stdout.strip()

def http(method, path, body=None, key=ANON, token=None):
    r = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body is not None else None,
        headers={"apikey": key, "Authorization": f"Bearer {token or key}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(r) as x: return x.status, json.loads(x.read() or "null")
    except urllib.error.HTTPError as e: return e.code, json.loads(e.read() or "null")

def token(email, pw): return http("POST", "/auth/v1/token?grant_type=password", {"email": email, "password": pw})[1]["access_token"]

PW = "Correct-horse-9"
_, owner = http("POST", "/auth/v1/admin/users", {"email": "owner@e2e.test", "password": PW, "email_confirm": True}, SERVICE)
biz = sql("insert into business_profiles(name) values ('E2E Traders') returning id")
sql(f"insert into profiles(user_id,business_id,role) values ('{owner['id']}','{biz}','owner')")
code, body = http("POST", "/auth/v1/signup", {"email": "probe@e2e.test", "password": PW})
check("public signup is refused", code >= 400)

def login(ctx, email):
    p = ctx.new_page(); p.set_default_timeout(20000)
    p.goto(APP + "/login"); p.fill("input[name=email]", email); p.fill("input[name=password]", PW)
    p.click("button[type=submit]"); p.wait_for_url(re.compile(r"/(dashboard|my)$")); return p

def see(locator):
    try: locator.first.wait_for(state="visible"); return True
    except Exception: return False

def lands(p, suffix):
    try: p.wait_for_url(re.compile(re.escape(suffix) + "$")); return True
    except Exception: return False

def confirm(p, label):
    p.get_by_role("alertdialog").get_by_role("button", name=label, exact=True).click()

with sync_playwright() as pw:
    br = pw.chromium.launch()
    errors = []
    def context(**kw):
        c = br.new_context(**kw); c.on("page", lambda p: p.on("pageerror", lambda e: errors.append(str(e)))); return c

    anon = context().new_page(); anon.goto(APP + "/bills"); check("unauthenticated visitor is sent to login", anon.url.endswith("/login"))
    res = anon.goto(APP + "/login")
    check("security headers present", res.headers.get("x-frame-options") == "DENY" and "frame-ancestors" in res.headers.get("content-security-policy", "") and "x-powered-by" not in res.headers)

    octx = context(); o = login(octx, "owner@e2e.test")
    check("session cookie is HttpOnly", all(c["httpOnly"] for c in octx.cookies() if c["name"].startswith("sb-")) and any(c["name"].startswith("sb-") for c in octx.cookies()))

    # 1. Monday route
    o.goto(APP + "/routes"); o.get_by_role("button", name="Create route").click()
    dlg = o.get_by_role("dialog"); dlg.locator("input[name=name]").fill("Jayanagar"); dlg.locator("select[name=weekday]").select_option("1")
    dlg.get_by_role("button", name="Create route").click(); o.get_by_text("Route created.").first.wait_for()
    o.keyboard.press("Escape"); o.get_by_role("cell", name="Jayanagar", exact=True).wait_for()
    check("E2E 1: Monday route created", True)
    route = sql("select id from routes where name='Jayanagar'")

    # 2. ten bills through the form
    def add_bills(first, numbers, amount):
        o.goto(APP + "/bills"); o.get_by_role("button", name="Add bill").first.click()
        d = o.get_by_role("dialog"); d.locator("select").select_option(route)
        d.get_by_label("Bill number").fill(first)
        for n in numbers:
            d.get_by_label("Amount (₹)").fill(str(amount)); d.get_by_role("button", name="Save bill").click()
            expect(d.get_by_label("Amount (₹)")).to_have_value("")
        o.keyboard.press("Escape")
    add_bills("JN-001", range(10), 1000)
    check("E2E 2: ten bills on the route", sql(f"select count(*) from bills where route_id='{route}'") == "10")

    # salespeople accept real invitations (email transport is not configured, so the link token is supplied here)
    def invite(name, email):
        t = token("owner@e2e.test", PW)
        _, sp = http("POST", "/rest/v1/rpc/create_salesperson", {"p_name": name}, token=t)
        raw = secrets.token_urlsafe(32)
        http("POST", "/rest/v1/rpc/create_invitation", {"p_salesperson": sp, "p_email": email, "p_token_hash": hashlib.sha256(raw.encode()).hexdigest()}, token=t)
        c = context(viewport={"width": 390, "height": 844}); p = c.new_page(); p.set_default_timeout(20000)
        p.goto(APP + "/invite/" + raw); p.fill("input[name=password]", PW); p.fill("input[name=confirm]", PW)
        p.get_by_role("button", name="Create account").click(); p.wait_for_url(re.compile(r"/my$"))
        check(f"invitation accepted through real Auth: {name}", True)
        again = c.new_page(); again.goto(APP + "/invite/" + raw)
        h = again.goto(APP + "/invite/" + raw).headers
        check("invitation pages are never cached or leaked by Referer", h.get("referrer-policy") == "no-referrer" and "no-store" in h.get("cache-control", ""))
        check("used invitation link is dead", see(again.get_by_text("Invitation unavailable"))); again.close()
        return c, p, sp
    actx, a, spa = invite("Asha", "asha@e2e.test")
    bctx, b, spb = invite("Bala", "bala@e2e.test")

    # 3. assign all ten to A
    o.goto(APP + "/assignments")
    for box in o.locator("input[name=bill]").all(): box.check()
    o.select_option("select[name=salesperson][aria-label=Salesperson]", spa); o.get_by_role("button", name="Assign selected bills").click()
    o.get_by_text("Assigned 10 bills.").first.wait_for()
    check("E2E 3: ten bills assigned to A", sql("select count(*) from collection_assignment_items where released_at is null") == "10")

    # 4-5. A views the route and submits four partial payments
    a.goto(APP + "/my/routes"); a.get_by_role("link", name=re.compile("Jayanagar")).first.click(); a.wait_for_url(re.compile("/my/routes/"))
    check("E2E 4: A sees ten bills (phone layout)", see(a.locator("li:visible", has_text="10 bills")))
    a.wait_for_load_state("networkidle"); a.screenshot(path=f"{SHOTS}/sp-route-phone.png", full_page=True)
    check("phone route sheet does not scroll sideways", a.evaluate("document.documentElement.scrollWidth <= window.innerWidth"))
    ids = sql(f"select string_agg(id::text, ',' order by bill_number) from bills where route_id='{route}'").split(",")
    for i in range(4):
        a.goto(f"{APP}/my/collect/{ids[i]}"); a.get_by_label("Amount collected (₹)").fill("250")
        a.get_by_role("button", name="Submit for verification").click(); a.wait_for_url(re.compile(r"/my$"))
    check("E2E 5: four pending submissions", sql("select count(*) from collection_submissions where status='pending'") == "4")

    # 6. owner verifies
    for _ in range(4):
        o.goto(APP + "/verification"); o.get_by_role("button", name="Verify", exact=True).first.click(); confirm(o, "Verify")
        o.get_by_text("Collection verified and added to the ledger.").first.wait_for()
    check("E2E 6: four payments verified", sql("select count(*)||':'||sum(amount)::int from payments") == "4:1000")

    def sheet_foot():
        o.goto(f"{APP}/routes/{route}"); o.locator("tfoot").wait_for(); return o.locator("tfoot").inner_text().replace("\n", " ").replace("\t", " ")
    f = sheet_foot(); check("E2E 7: sheet shows collected ₹1,000 and outstanding ₹9,000", "₹1,000" in f and "₹9,000" in f)

    # 8-9. five more bills
    add_bills("JN-011", range(5), 500)
    f = sheet_foot(); check("E2E 8-9: 15 bills, older unpaid retained, ₹11,500 outstanding", "15 bills" in f and "₹11,500" in f)

    # 10. reassign one bill to B through the UI (confirmation dialog)
    o.goto(APP + "/assignments")
    row = o.locator("form", has=o.locator(f"input[name=bill][value='{ids[4]}']")).filter(has=o.get_by_role("button", name="Reassign"))
    row.locator("select").select_option(spb); row.locator("input[name=reason]").fill("area change")
    row.get_by_role("button", name="Reassign").click(); confirm(o, "Reassign")
    o.get_by_text("Bill reassigned.").first.wait_for()
    check("E2E 10: reassigned to B", True)

    res = a.goto(f"{APP}/my/collect/{ids[4]}")
    check("E2E 11: A can no longer open collection for it", a.get_by_role("button", name="Submit for verification").count() == 0)
    b.goto(f"{APP}/my/collect/{ids[4]}"); b.get_by_label("Amount collected (₹)").fill("100")
    b.get_by_role("button", name="Submit for verification").click(); b.wait_for_url(re.compile(r"/my$"))
    check("E2E 12: B collects it", sql(f"select count(*) from collection_submissions where salesperson_id='{spb}'") == "1")
    a.goto(f"{APP}/my/routes/{route}"); b.goto(f"{APP}/my/routes/{route}")
    check("E2E 13: each sees only own bills", see(a.locator("li:visible", has_text="9 bills")) and see(b.locator("li:visible", has_text="1 bills")) and a.get_by_text("JN-005").count() == 0)

    o.goto(APP + "/routes"); r = o.get_by_role("row", name=re.compile("Jayanagar")).inner_text()
    check("E2E 14: route summary totals", "15" in r and "₹11,500" in r)
    o.goto(f"{APP}/routes/{route}"); o.locator("tfoot").wait_for()
    check("E2E 15: printable sheet lists all 15", o.locator("tbody tr").count() == 15)
    o.emulate_media(media="print"); o.screenshot(path=f"{SHOTS}/owner-sheet-print.png", full_page=True); o.emulate_media(media="screen")

    # 16-18
    o.goto(APP + "/routes"); o.get_by_role("row", name=re.compile("Jayanagar")).get_by_role("button", name="Edit").click()
    d = o.get_by_role("dialog"); d.locator("select[name=active]").select_option("false"); d.get_by_role("button", name="Save changes").click()
    o.get_by_text("Route updated.").first.wait_for(); check("E2E 16: route deactivated", True)
    o.goto(f"{APP}/bills/{ids[0]}")
    check("E2E 17: existing bill readable, route shown", see(o.get_by_text("Jayanagar")))
    o.get_by_role("button", name="Save route").click(); o.get_by_text("Bill route updated.").first.wait_for()
    check("saving the unchanged inactive route succeeds", True)
    o.goto(APP + "/bills"); o.get_by_role("button", name="Add bill").first.click()
    check("E2E 18: inactive route not offered for new bills", o.get_by_role("dialog").locator("select option", has_text="Jayanagar").count() == 0)
    code, body = http("POST", "/rest/v1/rpc/create_bill", {"p_prefix": "ZZ-", "p_number": 1, "p_pad": 0, "p_amount": "1", "p_bill_date": None, "p_due": None, "p_notes": None, "p_route_id": route}, token=token("owner@e2e.test", PW))
    check("E2E 18: database refuses a direct API insert", code >= 400 and "INVALID_ROUTE" in json.dumps(body))

    # a refused save keeps the typed values
    o.goto(APP + "/routes"); o.get_by_role("button", name="Create route").click()
    d = o.get_by_role("dialog"); d.locator("input[name=name]").fill("jayanagar"); d.locator("select[name=weekday]").select_option("4")
    d.get_by_role("button", name="Create route").click(); d.get_by_role("alert").wait_for()
    check("duplicate route name is refused and the form keeps its values", d.locator("input[name=name]").input_value() == "jayanagar" and d.locator("select[name=weekday]").input_value() == "4")

    # authorization probes
    a.goto(APP + "/bills"); check("salesperson is redirected away from owner pages", lands(a, "/my"))
    check("salesperson export is 403", a.request.get(APP + "/archive/export").status == 403)
    ta = token("asha@e2e.test", PW)
    check("salesperson cannot read bills over the API", http("GET", "/rest/v1/bills?select=id", token=ta)[1] == [])
    check("salesperson cannot write tables over the API", http("POST", "/rest/v1/routes", {"business_id": biz, "name": "x", "visit_weekday": 1}, token=ta)[0] >= 400)
    check("direct record_handover is refused through the API", http("POST", "/rest/v1/rpc/record_handover", {"p_mode": "period", "p_assignment": None, "p_salesperson": spa, "p_from": "2020-01-01", "p_to": "2099-01-01", "p_date": None, "p_reported_cash": 1, "p_reported_digital": 0, "p_notes": None}, token=token("owner@e2e.test", PW))[1].get("code") == "42501" and sql("select count(*) from cash_handovers") == "0")
    check("anon cannot call RPCs", http("POST", "/rest/v1/rpc/sp_route_summary", {})[0] >= 400)

    # > 1000 rows with PostgREST capping every response at 1000
    big = sql(f"insert into routes(business_id,name,visit_weekday) values ('{biz}','Bulk',3) returning id")
    sql(f"insert into bills(business_id,bill_number,series_prefix,amount,bill_date,created_by,route_id) select '{biz}','BULK-'||lpad(g::text,5,'0'),'BULK-',10,current_date-1,'{owner['id']}','{big}' from generate_series(1,1300) g")
    t = token("owner@e2e.test", PW)
    all_ids = sql(f"select string_agg(id::text, ',' order by bill_number) from bills where route_id='{big}'").split(",")
    for i in range(3): http("POST", "/rest/v1/rpc/assign_bills", {"p_salesperson": spa, "p_bills": all_ids[i*500:(i+1)*500], "p_notes": None}, token=t)
    check("PostgREST really caps at 1000", len(http("GET", "/rest/v1/bills?select=id", token=t)[1]) == 1000)
    o.goto(f"{APP}/routes/{big}"); o.locator("tfoot").wait_for(); foot = o.locator("tfoot").inner_text()
    check("owner sheet first page: 500 rows, totals for all 1300", o.locator("tbody tr").count() == 500 and "1300 bills" in foot and "₹13,000" in foot)
    o.goto(f"{APP}/routes/{big}/print"); o.locator("tfoot").wait_for(); foot = o.locator("tfoot").inner_text()
    check("owner sheet renders all 1300 rows and total", o.locator("tbody tr").count() == 1300 and "1300 bills" in foot and "₹13,000" in foot)
    a.goto(f"{APP}/my/routes/{big}"); a.locator("tfoot").first.wait_for(state="attached")
    check("salesperson first page: 500 rows", a.locator("tbody tr").count() == 500 and see(a.locator("li:visible", has_text="1300 bills")))
    a.goto(f"{APP}/my/routes/{big}/print"); a.locator("tfoot").first.wait_for(state="attached")
    check("salesperson sheet holds all 1300", a.locator("tbody tr").count() == 1300 and "1300 bills" in a.locator("tfoot").inner_text())
    a.goto(APP + "/my/routes"); check("salesperson route totals complete", see(a.get_by_text("1300 unpaid bills")))
    a.goto(APP + "/my?page=27"); check("salesperson can reach bills past 1000", see(a.get_by_text("Page 27 of 27")))
    a.goto(f"{APP}/my/collect/{all_ids[-1]}"); see(a.get_by_role("button", name="Submit for verification")); check("bill #1300 can be collected", a.get_by_role("button", name="Submit for verification").count() == 1)
    o.goto(APP + "/salespeople"); check("open-item count not capped", see(o.get_by_text("1309 active bills")))

    # 11,315 bills: every page walked through the UI, then the print view
    huge = sql(f"insert into routes(business_id,name,visit_weekday) values ('{biz}','Huge',4) returning id")
    sql(f"insert into bills(business_id,bill_number,series_prefix,amount,bill_date,created_by,route_id) select '{biz}','HG-'||lpad(g::text,5,'0'),'HG-',10,current_date-(g%40),'{owner['id']}','{huge}' from generate_series(1,11315) g")
    seen = []; pages = 0; o.goto(f"{APP}/routes/{huge}")
    while True:
        o.locator("tfoot").wait_for(); first = o.locator("tbody tr td:first-child").first.inner_text()
        seen += o.locator("tbody tr td:first-child").all_inner_texts(); pages += 1
        nxt = o.get_by_role("link", name="Next page")
        if nxt.count() == 0: break
        nxt.click()
        try: o.wait_for_function("f => { const c = document.querySelector('tbody tr td'); return !!c && c.innerText !== f }", arg=first)
        except Exception:
            print("STUCK page", pages, o.url, first, o.locator("body").inner_text()[:600], errors[-3:], flush=True); raise
    check("11315 bills: 23 screen pages, each bill exactly once", pages == 23 and len(seen) == 11315 and len(set(seen)) == 11315)
    t0 = time.time(); o.goto(f"{APP}/routes/{huge}/print", timeout=120000); o.locator("tfoot").wait_for(timeout=120000)
    printed = o.locator("tbody tr td:first-child").all_text_contents(); foot = o.locator("tfoot").inner_text()
    check("11315 bills: print view complete and in the same order", printed == seen and "11315 bills" in foot and "₹1,13,150" in foot)
    print(f"print view load {time.time()-t0:.1f}s")
    o.emulate_media(media="print"); pdf = o.pdf(format="A4", landscape=True); o.emulate_media(media="screen")
    open(f"{SHOTS}/huge-sheet.pdf", "wb").write(pdf); check("11315 bills: PDF generated", len(pdf) > 100000)

    # paging must commit every time: a route-level loading.tsx made about 1 in 10 of these clicks silently do nothing
    for who, pg, path in (("owner", o, f"/routes/{huge}"), ("owner", o, "/bills"), ("salesperson", a, "/my")):
        stuck = 0
        for _ in range(40):
            pg.goto(APP + path); u = pg.url; pg.get_by_role("link", name=re.compile("^Next")).first.click()
            try: pg.wait_for_url(lambda x: x != u, timeout=8000)
            except Exception: stuck += 1
        check(f"{who} {path.split('/')[1]}: 40 of 40 next-page clicks arrive", stuck == 0)

    # handover saved by the server but the response is lost, then retried (also after a reload)
    n0 = int(sql("select count(*) from cash_handovers"))
    url = f"{APP}/handovers?mode=period&salesperson={spa}&from=2020-01-01&to=2099-01-01"
    def lose(r):
        if r.request.method == "POST": r.fetch(); r.abort()
        else: r.continue_()
    for reload in (False, True):
        o.goto(url); o.locator("form", has=o.get_by_role("button", name="Record handover")).locator("input[name=cash]").fill("7" if reload else "5")
        o.route("**/handovers*", lose); o.get_by_role("button", name="Record handover").click()
        o.get_by_role("alert").filter(has_text="safe to press Record again").wait_for(); o.unroute("**/handovers*")
        if reload: o.goto(url); o.locator("form", has=o.get_by_role("button", name="Record handover")).locator("input[name=cash]").fill("7")
        o.get_by_role("button", name="Record handover").click(); o.get_by_text("already recorded").first.wait_for()
        n0 += 1
        check(f"lost response then retry{' after reload' if reload else ''}: one handover", int(sql("select count(*) from cash_handovers")) == n0)
    o.locator("form", has=o.get_by_role("button", name="Record handover")).locator("input[name=cash]").fill("7"); o.get_by_role("button", name="Record handover").click(); o.get_by_text("Handover recorded.").first.wait_for()
    check("next submission after a confirmed one is a new handover", int(sql("select count(*) from cash_handovers")) == n0 + 1)
    errors[:] = [e for e in errors if "Failed to fetch" not in e and "ERR_FAILED" not in e]

    # every screen renders without an error banner or server error
    for path in ["/dashboard", "/bills", "/routes", "/routes/none", "/assignments", "/collections", "/verification", "/handovers", "/salespeople", "/reports", "/archive"]:
        res = o.goto(APP + path); o.wait_for_load_state("networkidle"); check(f"owner {path} renders", res.status == 200 and o.get_by_text("We could not load").count() == 0)
    for path in ["/my", "/my/history", "/my/routes", "/my/handovers"]:
        res = a.goto(APP + path); a.wait_for_load_state("networkidle"); check(f"salesperson {path} renders", res.status == 200 and a.get_by_text("We could not load").count() == 0)
    check("CSV export downloads", o.request.get(APP + "/archive/export").status == 200)

    # deactivation cuts an existing session
    http("POST", "/rest/v1/rpc/deactivate_salesperson", {"p_id": spb, "p_reason": "e2e"}, token=token("owner@e2e.test", PW))
    b.goto(APP + "/my"); check("deactivated salesperson loses access immediately", lands(b, "/no-access"))

    # login throttling (10 attempts per account+address)
    x = context().new_page()
    for i in range(11):
        x.goto(APP + "/login"); x.fill("input[name=email]", "owner@e2e.test"); x.fill("input[name=password]", "wrong-password")
        x.click("button[type=submit]"); x.wait_for_url(re.compile("error="))
    check("eleventh bad login is throttled", "error=limit" in x.url)
    check("no uncaught browser errors", not errors); errors and print(errors[:5])
    br.close()

bad = [n for n, ok in results if not ok]
print(f"E2E: {len(results)-len(bad)} passed, {len(bad)} failed"); sys.exit(1 if bad else 0)

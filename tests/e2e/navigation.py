"""Every next-page click must arrive. Run after acceptance.py (uses its accounts and bulk routes).
A route-level loading.tsx made a share of these clicks silently do nothing (vercel/next.js#86151)."""
import os, re, subprocess, sys
from playwright.sync_api import sync_playwright
APP = os.environ.get("E2E_APP_URL", "http://localhost:3000"); DB = os.environ.get("E2E_DB", "collection_live")
assert "localhost" in APP, "local stack only"
N = int(os.environ.get("E2E_NAV_CLICKS", "40"))
def sql(q): return subprocess.run(["psql", "-XAtq", "-v", "ON_ERROR_STOP=1", "-d", DB, "-c", q], check=True, capture_output=True, text=True).stdout.strip()
sql("delete from rate_limits")
huge = sql("select id from routes where name='Huge'"); bad = 0
with sync_playwright() as pw:
    br = pw.chromium.launch()
    def login(email):
        p = br.new_context().new_page(); p.set_default_timeout(20000); p.goto(APP + "/login")
        p.fill("input[name=email]", email); p.fill("input[name=password]", "Correct-horse-9"); p.click("button[type=submit]")
        p.wait_for_url(re.compile(r"/(dashboard|my)$")); return p
    o, a = login("owner@e2e.test"), login("asha@e2e.test")
    for who, pg, path in (("owner", o, f"/routes/{huge}"), ("owner", o, "/bills"), ("salesperson", a, "/my")):
        stuck = 0
        for _ in range(N):
            pg.goto(APP + path); u = pg.url; pg.get_by_role("link", name=re.compile("^Next")).first.click()
            try: pg.wait_for_url(lambda x: x != u, timeout=8000)
            except Exception: stuck += 1
        bad += stuck > 0
        print(f"{'PASS' if not stuck else 'FAIL'} {who} {path.split('/')[1]}: {N - stuck} of {N} next-page clicks arrive", flush=True)
    br.close()
print(f"NAVIGATION: {3 - bad} passed, {bad} failed"); sys.exit(1 if bad else 0)

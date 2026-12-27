import test from "node:test";
import assert from "node:assert/strict";
import { activeHref, navFor, OWNER_NAV } from "../src/lib/nav.ts";

test("owner and salesperson get their own navigation; inactive users get none", () => {
  assert.equal(navFor("owner", true).length, OWNER_NAV.length);
  assert.deepEqual(navFor("salesperson", true).map(i => i.href), ["/my", "/my/history", "/my/routes", "/my/handovers"]);
  assert.deepEqual(navFor("owner", false), []);
  assert.deepEqual(navFor("salesperson", false), []);
  assert.ok(![...OWNER_NAV, ...navFor("salesperson", true)].some(i => /customer/i.test(i.href + i.label)), "no customer entries in any navigation");
});
test("the longest matching prefix wins, so /my never lights up on /my/history", () => {
  const sp = navFor("salesperson", true);
  assert.equal(activeHref(sp, "/my"), "/my");
  assert.equal(activeHref(sp, "/my/history"), "/my/history");
  assert.equal(activeHref(sp, "/my/routes/abc"), "/my/routes");
  assert.equal(activeHref(sp, "/my/handovers"), "/my/handovers");
});
test("the record-payment screen belongs to the salesperson dashboard", () => {
  assert.equal(activeHref(navFor("salesperson", true), "/my/collect/abc-123"), "/my");
});
test("detail pages stay under their section and unrelated paths match nothing", () => {
  assert.equal(activeHref(OWNER_NAV, "/bills/xyz"), "/bills");
  assert.equal(activeHref(OWNER_NAV, "/billsfoo"), null);
  assert.equal(activeHref(OWNER_NAV, "/login"), null);
  assert.equal(activeHref(OWNER_NAV, null), null);
});

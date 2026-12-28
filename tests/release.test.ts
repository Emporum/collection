import test from "node:test";
import assert from "node:assert/strict";
import { likePattern } from "../src/lib/search.ts";
import { applyBillFilters } from "../src/lib/billFilters.ts";
import { ageDays, parseSheet } from "../src/lib/routeSheet.ts";
import { csvRow } from "../src/lib/csv.ts";
import { friendlyError, ERROR_MESSAGES } from "../src/lib/errors.ts";
import { cookieOptions } from "../src/lib/cookies.ts";

const recorder = () => { const calls: unknown[][] = []; const q: any = new Proxy({}, { get: (_t, m: string) => (...a: unknown[]) => { calls.push([m, ...a]); return q; } }); return { q, calls }; };

test("search text cannot inject wildcards or escapes", () => {
  assert.equal(likePattern("INV_%*\\ 1"), "%INV 1%");
  assert.equal(likePattern("%%%"), null);
  assert.equal(likePattern(undefined), null);
});
test("bill filters: a single day is From = To, invalid values are ignored, order is total", () => {
  const { q, calls } = recorder();
  applyBillFilters(q, { from: "2026-12-01", to: "2026-12-01", route: "none", sp: "x", status: "bogus", sort: "drop table" });
  assert.deepEqual(calls, [["eq", "is_archived", false], ["is", "route_id", null], ["gte", "bill_date", "2026-12-01"], ["lte", "bill_date", "2026-12-01"],
    ["order", "bill_date", { ascending: false }], ["order", "bill_id"]]);
});
test("an incomplete route sheet is rejected, never shown as zero", () => {
  const base = { bill_count: 1, total_amount: "10", total_collected: "0", total_balance: "10", total_pending: "0" };
  assert.equal(parseSheet(null), null);
  assert.equal(parseSheet({ ...base, bills: [] }), null);
  assert.equal(parseSheet({ ...base, bills: [], too_large: true })?.totals.balance, 1000);
  assert.equal(parseSheet({ ...base, bills: [{}] })?.count, 1);
  assert.equal(ageDays("2026-12-20", "2026-12-27"), 7);
});
test("CSV export cannot be split into formula cells", () => {
  assert.equal(csvRow(['A",=1+1,"5'], [0]).startsWith('"=""'), true);
  assert.equal(csvRow(["002001"], [0]), '="002001"');
  assert.equal(csvRow(["=cmd", "-5.00"]), "'=cmd,-5.00");
});
test("length-constraint violations get a useful message; the session cookie is script-proof", () => {
  assert.equal(friendlyError('new row violates check constraint "return_requests_reason_len_chk"', "23514"), ERROR_MESSAGES.TEXT_TOO_LONG);
  assert.equal(cookieOptions.httpOnly, true);
});

// A route-level loading.tsx can leave a client navigation or server-action refresh uncommitted (vercel/next.js#86151):
// paging and forms then silently stop responding. Do not add one back without repeating the browser paging check.
test("no route has a loading.tsx boundary", async () => {
  const { readdirSync } = await import("node:fs");
  assert.deepEqual(readdirSync("src/app", { recursive: true }).filter(f => /(^|[\\/])loading\.[jt]sx?$/.test(String(f))), []);
});

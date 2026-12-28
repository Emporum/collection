import { test } from "node:test";
import assert from "node:assert/strict";
import { loadCompleteSheet, type SheetBill, type SheetPage, type Totals } from "../src/lib/routeSheet.ts";
import { printSheet } from "../src/lib/printSheet.ts";
import { clearKey, pendingKey } from "../src/lib/idempotencyKey.ts";

const bill = (i: number): SheetBill => ({ bill_id: `b${i}`, bill_number: `${i}`, bill_date: "2026-01-01", amount: "1.00", collected: "0.00", balance: "1.00", pending: "0.00" });
const totals = (n: number): Totals => ({ count: n, amount: n * 100, collected: 0, balance: n * 100, pending: 0 });
const sheet = (n: number, claimed = n): SheetPage => ({ bills: Array.from({ length: n }, (_, i) => bill(i + 1)), hasMore: false, totals: totals(claimed) });
test("loads the whole sheet and reconciles", async () => assert.equal((await loadCompleteSheet(async () => sheet(11315)))?.bills.length, 11315));
test("never returns a sheet that disagrees with its totals", async () => assert.equal(await loadCompleteSheet(async () => sheet(11315, 11316)), null));
test("a failed load yields nothing", async () => assert.equal(await loadCompleteSheet(async () => null), null));
test("a sheet with a repeated bill, a missing total or more rows to come yields nothing", async () => {
  const ok = sheet(3);
  for (const bad of [{ ...ok, bills: [ok.bills[0]!, ok.bills[0]!, ok.bills[2]!] }, { ...ok, totals: null }, { ...ok, hasMore: true }])
    assert.equal(await loadCompleteSheet(async () => bad), null);
});
test("handover key is reused until cleared, including with blocked storage", () => {
  const data = new Map<string, string>(); let n = 0; const make = () => `k${++n}`;
  const store = () => ({ getItem: (k: string) => data.get(k) ?? null, setItem: (k: string, v: string) => void data.set(k, v), removeItem: (k: string) => void data.delete(k) });
  assert.equal(pendingKey("a", store, make), "k1"); assert.equal(pendingKey("a", store, make), "k1"); assert.equal(pendingKey("b", store, make), "k2");
  clearKey("a", store); assert.equal(pendingKey("a", store, make), "k3");
  const blocked = () => { throw new Error("blocked"); };
  assert.equal(pendingKey("c", blocked, make), pendingKey("c", blocked, make));
});
test("print document escapes text, keeps every row and has one totals footer", () => {
  const bills = Array.from({ length: 1201 }, (_, i) => ({ ...bill(i), bill_number: i ? `${i}` : "<img src=x>" }));
  const html = printSheet({ title: "<script>", subtitle: "s", back: "/routes", generated: "now", today: "2026-01-02", owner: true, bills, totals: totals(1201) });
  assert.ok(!html.includes("<img") && !html.includes("<script>"));
  assert.equal(html.split("<tbody>").length - 1, 3); assert.equal(html.split("<tfoot>").length - 1, 1); assert.equal(html.split("<tr><td>").length - 1, 1201);
});

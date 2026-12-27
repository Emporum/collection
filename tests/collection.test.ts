import test from "node:test"; import assert from "node:assert/strict";
import { summarizeCollection, retentionUntil, discrepancy } from "../src/lib/collection.ts";
const p = (r: number) => r * 100;
test("₹8,500 bill: 5,000 then 3,500", () => {
  const a = summarizeCollection([{ billNo: "B1", amount: p(8500), collected: 0, entry: p(5000) }]);
  assert.equal(a.outstanding, p(3500));
  const b = summarizeCollection([{ billNo: "B1", amount: p(8500), collected: p(5000), entry: p(3500) }]);
  assert.equal(b.outstanding, 0); assert.equal(b.perBill[0]!.status, "paid");
});
test("₹25,000 assigned, ₹17,300 collected across three bills", () => {
  const s = summarizeCollection([
    { billNo: "INV 2001", amount: p(10000), collected: 0, entry: p(10000) },
    { billNo: "INV 2002", amount: p(8000), collected: 0, entry: p(5000) },
    { billNo: "INV 2003", amount: p(7000), collected: 0, entry: p(2300) }]);
  assert.equal(s.assigned, p(25000)); assert.equal(s.totalCollected, p(17300)); assert.equal(s.outstanding, p(7700));
  assert.deepEqual(s.perBill.map(x => [x.billNo, x.balance, x.status]),
    [["INV 2001", 0, "paid"], ["INV 2002", p(3000), "partial"], ["INV 2003", p(4700), "partial"]]);
});
test("overpayment is rejected", () => {
  const s = summarizeCollection([{ billNo: "B", amount: p(100), collected: p(100), entry: p(1) }]);
  assert.equal(s.errors.length, 1);
});
test("handover discrepancy ₹12,000 - ₹10,000 = ₹2,000", () => { assert.equal(discrepancy(p(12000), p(10000)), p(2000)); });
test("retention is 24 months, clamped to month end", () => {
  assert.equal(retentionUntil("2026-10-24"), "2028-10-24");
  assert.equal(retentionUntil("2024-02-29"), "2026-02-28");
});
import { todayIST } from "../src/lib/dates.ts";
test("IST date rolls over at 18:30 UTC", () => {
  assert.equal(todayIST(new Date("2026-10-24T18:29:00Z")), "2026-10-24");
  assert.equal(todayIST(new Date("2026-10-24T18:31:00Z")), "2026-10-25");
});

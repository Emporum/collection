import test from "node:test";
import assert from "node:assert/strict";
import { addBillInput, collectionInput, dateOrUndef, isEmail, isIsoDate, isUuid, submitInput, uuidOrUndef } from "../src/lib/validate.ts";
import { parseRupees } from "../src/lib/money.ts";
import { pageRange } from "../src/lib/paging.ts";

const U = "a3000000-0000-0000-0000-000000000001";
test("uuid / date / email guards", () => {
  assert.ok(isUuid(U)); assert.ok(!isUuid("not-a-uuid")); assert.ok(!isUuid(undefined)); assert.ok(!isUuid(`${U}; drop table bills`));
  assert.ok(isIsoDate("2026-02-28")); assert.ok(!isIsoDate("2026-02-31")); assert.ok(!isIsoDate("26-2-3")); assert.ok(!isIsoDate(20260228));
  assert.equal(uuidOrUndef("x"), undefined); assert.equal(dateOrUndef("2026-13-01"), undefined); assert.equal(dateOrUndef("2026-12-01"), "2026-12-01");
  assert.ok(isEmail("a@b.co")); assert.ok(!isEmail("a@b")); assert.ok(!isEmail("a b@c.de")); assert.ok(!isEmail("a@b.co".padStart(260, "x")));
});
test("collection input: well-formed passes; tampered shapes are rejected, not thrown on", () => {
  const ok = { items: [{ billId: U, amount: "10" }], method: "cash", reportedBy: "", date: "", key: "12345678" };
  assert.ok(collectionInput.safeParse(ok).success);
  for (const bad of [null, "x", {}, { ...ok, items: "no" }, { ...ok, items: [{ billId: "x", amount: "1" }] }, { ...ok, items: [{ billId: U, amount: 5 }] },
    { ...ok, method: "bitcoin" }, { ...ok, date: "2026-02-31" }, { ...ok, key: "short" }, { ...ok, items: Array(201).fill({ billId: U, amount: "1" }) }])
    assert.equal(collectionInput.safeParse(bad).success, false, JSON.stringify(bad)?.slice(0, 60));
});
test("submit and add-bill inputs", () => {
  const s = { billId: U, amount: "5", method: "upi", date: "2026-01-01", ref: "r", notes: "n", key: "abcdefgh" };
  assert.ok(submitInput.safeParse(s).success);
  assert.equal(submitInput.safeParse({ ...s, notes: "x".repeat(501) }).success, false);
  assert.equal(submitInput.safeParse({ ...s, billId: "1" }).success, false);
  assert.ok(addBillInput.safeParse({ billNumber: " INV 5 ", amount: "10", routeId: "a1000000-0000-0000-0000-000000000001" }).success);
  assert.equal(addBillInput.safeParse({ billNumber: "INV 5", amount: "10" }).success, false);
  assert.equal(addBillInput.safeParse({ billNumber: "   ", amount: "10" }).success, false);
});
test("parseRupees refuses amounts whose paise value is not exactly representable", () => {
  assert.equal(parseRupees("1,25,000.50"), 12500050);
  assert.equal(parseRupees("90071992547409.91"), Number.MAX_SAFE_INTEGER);   // the largest exact value
  assert.equal(parseRupees("90071992547410.00"), null);
  assert.equal(parseRupees("12.345"), null);
});
test("pageRange tolerates junk and absurd page numbers", () => {
  assert.equal(pageRange({ page: "abc" }).page, 1); assert.equal(pageRange({ page: "-4" }).page, 1);
  assert.equal(pageRange({ page: "99999999999" }).page, 100000); assert.deepEqual(pageRange({ page: "3" }, 10), { page: 3, size: 10, from: 20, to: 29 });
});

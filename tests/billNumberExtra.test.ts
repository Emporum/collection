import test from "node:test"; import assert from "node:assert/strict";
import { parseBillNumber, nextBillNumber, formatBillNumber } from "../src/lib/billNumber.ts";
test("INV 2002 parses with width 0 (the exact audit failure case) and formats back unchanged", () => {
  const p = parseBillNumber("INV 2002")!; assert.deepEqual([p.prefix, p.number, p.width], ["INV ", 2002, 0]); assert.equal(formatBillNumber(p), "INV 2002");
});
test("INV 0001 keeps padding; sequential and rollover do not truncate", () => {
  assert.equal(parseBillNumber("INV 0001")!.width, 4); assert.equal(nextBillNumber("INV 0001"), "INV 0002");
  assert.equal(nextBillNumber("INV 9999"), "INV 10000"); assert.equal(nextBillNumber("W-007"), "W-008"); assert.equal(nextBillNumber("R-999"), "R-1000"); assert.equal(nextBillNumber("R-0999"), "R-1000");
});
test("numbers-only series and invalid formats fail safely", () => {
  const p = parseBillNumber("500")!; assert.deepEqual([p.prefix, p.number, p.width], ["", 500, 0]);
  assert.equal(parseBillNumber("INV"), null); assert.equal(parseBillNumber(""), null);
  assert.equal(parseBillNumber("X".repeat(21) + "1"), null, "prefix longer than the database allows");
  assert.equal(parseBillNumber("A0000000000000"), null, "padding wider than 12");
  assert.equal(parseBillNumber("A1234567890123456"), null, "more than 15 digits");
});
test("next-number search is bounded when every candidate 'exists'", () => { assert.equal(nextBillNumber("INV 1", () => true), null); });
test("skips existing numbers in order", () => { const taken = new Set(["INV 2003", "INV 2004"]); assert.equal(nextBillNumber("INV 2002", n => taken.has(n)), "INV 2005"); });

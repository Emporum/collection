import test from "node:test"; import assert from "node:assert/strict";
import { nextBillNumber, parseBillNumber, switchPrefix } from "../src/lib/billNumber.ts";
test("increments preserving prefix", () => {
  assert.equal(nextBillNumber("INV 2002"), "INV 2003");
  assert.equal(nextBillNumber("INV 2500"), "INV 2501");
  assert.equal(nextBillNumber("2026/2002"), "2026/2003");
});
test("zero padding", () => {
  assert.equal(nextBillNumber("BILL-002001"), "BILL-002002");
  assert.equal(nextBillNumber("INV 0099"), "INV 0100");
});
test("prefix change keeps sequence", () => { assert.equal(switchPrefix("INV 2004", "PAV "), "PAV 2005"); });
test("independent series do not interfere", () => {
  const inv = nextBillNumber("INV 10"); const pav = nextBillNumber("PAV 500");
  assert.equal(inv, "INV 11"); assert.equal(pav, "PAV 501");
});
test("skips existing numbers", () => {
  const taken = new Set(["INV 2003", "INV 2004"]);
  assert.equal(nextBillNumber("INV 2002", n => taken.has(n)), "INV 2005");
});
test("unparseable returns null", () => { assert.equal(parseBillNumber("INVOICE"), null); assert.equal(nextBillNumber("ABC"), null); });

import test from "node:test"; import assert from "node:assert/strict";
import { parseRupees, formatINR, toDecimalString } from "../src/lib/money.ts";
test("Indian grouping", () => {
  assert.equal(formatINR(12500000), "₹1,25,000");
  assert.equal(formatINR(850000), "₹8,500");
  assert.equal(formatINR(10), "₹0.10");
});
test("parse rejects bad input, no float drift", () => {
  assert.equal(parseRupees("₹1,25,000.50"), 12500050);
  assert.equal(parseRupees("-5"), null);
  assert.equal(parseRupees("abc"), null);
  assert.equal(parseRupees("0.1")! + parseRupees("0.2")!, parseRupees("0.3")!);
  assert.equal(toDecimalString(12345), "123.45");
});
import { csvRow } from "../src/lib/csv.ts";
test("csv keeps bill numbers as text and escapes quotes", () => {
  assert.equal(csvRow(["002001", 'a"b,c'], [0]), '="002001","a""b,c"');
  assert.equal(csvRow(["x", 1500]), "x,1500");
});
import { fromDb } from "../src/lib/money.ts";
test("fromDb reads DB decimals incl. negatives and never returns NaN", () => {
  assert.equal(fromDb("1200.50"), 120050); assert.equal(fromDb(1200.5), 120050); assert.equal(fromDb("-100.00"), -10000);
  assert.equal(fromDb(null), 0); assert.equal(fromDb("garbage"), 0); assert.equal(fromDb("10.005"), 0);
});
test("10.005 is rejected, not rounded", () => { assert.equal(parseRupees("10.005"), null); });

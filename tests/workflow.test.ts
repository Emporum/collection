import test from "node:test"; import assert from "node:assert/strict";
import { availablePaise, balancePaise, canSubmit, displayState } from "../src/lib/reserve.ts";
import { canCollect, transition } from "../src/lib/assignmentState.ts";
import { confirmOutcome, expectedCash, expectedDigital, cashHeld, needsReconciliation } from "../src/lib/handover.ts";
import { generateToken, hashToken, hashesEqual, isWellFormedToken, passwordProblem, inviteLink } from "../src/lib/invitation.ts";

test("pending submissions reserve balance (₹1,000 bill, ₹700 pending -> ₹300 available)", () => {
  const b = { amountPaise: 100000, verifiedPaise: 0, pendingPaise: 70000 };
  assert.equal(balancePaise(b), 100000); assert.equal(availablePaise(b), 30000);
  assert.deepEqual(canSubmit(b, 30000), { ok: true }); assert.deepEqual(canSubmit(b, 30001), { ok: false, reason: "OVERPAYMENT" });
});
test("amounts must be positive integers of paise; nothing left means NO_BALANCE", () => {
  const b = { amountPaise: 100000, verifiedPaise: 0, pendingPaise: 0 };
  assert.deepEqual(canSubmit(b, 0), { ok: false, reason: "INVALID" }); assert.deepEqual(canSubmit(b, -5), { ok: false, reason: "INVALID" }); assert.deepEqual(canSubmit(b, 10.5), { ok: false, reason: "INVALID" });
  assert.deepEqual(canSubmit({ amountPaise: 100, verifiedPaise: 100, pendingPaise: 0 }, 1), { ok: false, reason: "NO_BALANCE" });
});
test("full remaining balance reported shows Pending Verification, never Paid", () => {
  assert.equal(displayState({ amountPaise: 100000, verifiedPaise: 0, pendingPaise: 100000 }), "pending_verification");
  assert.equal(displayState({ amountPaise: 100000, verifiedPaise: 40000, pendingPaise: 60000 }), "pending_verification");
  assert.equal(displayState({ amountPaise: 100000, verifiedPaise: 40000, pendingPaise: 0 }), "partial");
  assert.equal(displayState({ amountPaise: 100000, verifiedPaise: 100000, pendingPaise: 0 }), "paid");
  assert.equal(displayState({ amountPaise: 100000, verifiedPaise: 0, pendingPaise: 0 }), "unpaid");
});
test("assignment lifecycle: return request blocks collection; reject reactivates; approve releases", () => {
  assert.equal(canCollect("active"), true); assert.equal(canCollect("pending_return"), false);
  assert.deepEqual(transition("active", "request_return"), { state: "pending_return" });
  assert.deepEqual(transition("pending_return", "reject_return"), { state: "active" });
  assert.deepEqual(transition("pending_return", "approve_return"), { state: "released", reason: "returned" });
  assert.deepEqual(transition("active", "verified_full_payment"), { state: "closed", reason: "paid" });
  assert.equal(transition("active", "approve_return"), null, "cannot approve a return that was never requested");
  assert.equal(transition("pending_return", "request_return"), null, "no second request while pending");
});
test("closed and released items never transition again (history is final)", () => {
  for (const ev of ["request_return", "reject_return", "approve_return", "reassign", "deactivate", "verified_full_payment"] as const) { assert.equal(transition("closed", ev), null); assert.equal(transition("released", ev), null); }
  assert.deepEqual(transition("pending_return", "deactivate"), { state: "released", reason: "deactivated" });
  assert.deepEqual(transition("active", "reassign"), { state: "released", reason: "reassigned" });
});
test("handover: cash and digital stay separate; pending counts toward expected", () => {
  const s = { cashVerified: 85000, cashPending: 25000, digitalVerified: 65000, digitalPending: 10000 };
  assert.equal(expectedCash(s), 110000); assert.equal(expectedDigital(s), 75000);
});
test("handover outcomes: exact -> confirmed; shortfall or surplus -> disputed and a reason is required", () => {
  const s = { cashVerified: 85000, cashPending: 25000, digitalVerified: 65000, digitalPending: 10000 };
  assert.deepEqual(confirmOutcome(s, 110000, 75000), { status: "confirmed", cashDiscrepancy: 0, digitalDiscrepancy: 0, reasonRequired: false });
  assert.deepEqual(confirmOutcome(s, 100000, 75000), { status: "disputed", cashDiscrepancy: 10000, digitalDiscrepancy: 0, reasonRequired: true });
  assert.deepEqual(confirmOutcome(s, 110000, 76000), { status: "disputed", cashDiscrepancy: 0, digitalDiscrepancy: -1000, reasonRequired: true });
});
test("cash held = reported cash minus confirmed cash", () => { assert.equal(cashHeld(110000, 100000), 10000); });
test("reconciliation only for completed handovers that already included the payment", () => {
  assert.equal(needsReconciliation({ confirmed: true, createdAt: 100 }, 90), true);
  assert.equal(needsReconciliation({ confirmed: true, createdAt: 100 }, 110), false, "payment arrived after the handover was recorded");
  assert.equal(needsReconciliation({ confirmed: false, createdAt: 100 }, 90), false, "handover not completed");
});
test("invitation tokens: 256-bit, URL-safe, unique; only SHA-256 hash is derived; comparison is constant-time", () => {
  const a = generateToken(), b = generateToken();
  assert.notEqual(a, b); assert.ok(isWellFormedToken(a)); assert.ok(!isWellFormedToken("short")); assert.ok(!isWellFormedToken(a + "!"));
  const h = hashToken(a); assert.match(h, /^[0-9a-f]{64}$/); assert.notEqual(h, a); assert.equal(h, hashToken(a)); assert.ok(hashesEqual(h, hashToken(a))); assert.ok(!hashesEqual(h, hashToken(b)));
  assert.ok(!hashesEqual(h, "abcd"), "different lengths never equal"); assert.ok(!hashesEqual("", ""), "empty never equal");
});
test("password rules and link building", () => {
  assert.equal(passwordProblem("short", "short") !== null, true); assert.equal(passwordProblem("longenough1", "different11") !== null, true); assert.equal(passwordProblem("longenough1", "longenough1"), null);
  assert.equal(inviteLink("https://app.example.com/", "TOK"), "https://app.example.com/invite/TOK");
});

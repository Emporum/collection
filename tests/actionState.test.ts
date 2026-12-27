import test from "node:test";
import assert from "node:assert/strict";
import { fail, failFrom, guard, isControlFlow, succeed, UNCONFIRMED } from "../src/lib/actionState.ts";

test("results are tagged and unique per call so the UI reacts to every one", async () => {
  const a = succeed("ok"), b = fail("no");
  assert.equal(a?.ok, true); assert.equal(b?.ok, false);
  assert.ok(failFrom({ message: "OVERPAYMENT" }) && !failFrom({ message: "OVERPAYMENT" })!.ok);
});
test("guard converts an unexpected exception into a returned error instead of throwing", async () => {
  const r = await guard(async () => { throw new Error("boom: contains row data 12345"); });
  assert.deepEqual({ ok: r!.ok, error: (r as { error: string }).error }, { ok: false, error: UNCONFIRMED });
  assert.ok(!(r as { error: string }).error.includes("12345"));
});
test("guard passes results through and rethrows framework control flow (redirect / notFound)", async () => {
  assert.equal((await guard(async () => succeed("fine")))!.ok, true);
  for (const digest of ["NEXT_REDIRECT;replace;/login;307;", "NEXT_NOT_FOUND", "DYNAMIC_SERVER_USAGE"]) {
    const err = Object.assign(new Error("x"), { digest });
    assert.equal(isControlFlow(err), true);
    await assert.rejects(guard(async () => { throw err; }), err);
  }
  assert.equal(isControlFlow(new Error("plain")), false);
  assert.equal(isControlFlow(null), false);
});

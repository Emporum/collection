import test from "node:test";
import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { ERROR_MESSAGES, INTERNAL_CODES, GENERIC_ERROR, SESSION_ERROR, errorCode, friendlyError } from "../src/lib/errors.ts";

test("every error code the database can raise is either translated or explicitly internal", () => {
  const dir = new URL("../supabase/migrations/", import.meta.url);
  // Raised only inside the customer functions that migration 0007 drops again. The historical migrations still contain them, but no
  // function in the final schema can raise them, so they need (and have) no user-facing translation.
  const REMOVED_IN_0007 = new Set(["CUSTOMER_NOT_FOUND", "NOT_ENABLED"]);
  const raised = new Set<string>();
  for (const f of readdirSync(dir).filter(f => f.endsWith(".sql")))
    for (const m of readFileSync(new URL(f, dir), "utf8").matchAll(/raise exception '([A-Z][A-Z0-9_]+)'/g)) if (!REMOVED_IN_0007.has(m[1]!)) raised.add(m[1]!);
  assert.ok(raised.size > 40, "the migrations were actually parsed");
  const missing = [...raised].filter(c => !(c in ERROR_MESSAGES) && !INTERNAL_CODES.has(c));
  assert.deepEqual(missing, [], `untranslated database error codes: ${missing.join(", ")}`);
});
test("translated and internal code sets do not overlap", () => { for (const c of INTERNAL_CODES) assert.ok(!(c in ERROR_MESSAGES), c); });
test("lookup is by exact code, never by substring", () => {
  assert.equal(errorCode("DUPLICATE_BILL_IN_REQUEST"), "DUPLICATE_BILL_IN_REQUEST");
  assert.equal(friendlyError("DUPLICATE_BILL_IN_REQUEST"), ERROR_MESSAGES.DUPLICATE_BILL_IN_REQUEST);
  assert.notEqual(friendlyError("DUPLICATE_BILL_IN_REQUEST"), ERROR_MESSAGES.DUPLICATE_BILL);
  assert.equal(friendlyError("INVITATION_NOT_PENDING"), ERROR_MESSAGES.INVITATION_NOT_PENDING);   // not swallowed by NOT_PENDING
  assert.equal(friendlyError("ERROR: OVERPAYMENT: 1500"), ERROR_MESSAGES.OVERPAYMENT);
});
test("permission and session failures get specific messages; unknown errors stay generic and leak nothing", () => {
  assert.equal(friendlyError("permission denied for table payments"), ERROR_MESSAGES.NOT_AUTHORIZED);
  assert.equal(friendlyError("x", "42501"), ERROR_MESSAGES.NOT_AUTHORIZED);
  assert.equal(friendlyError("JWT expired"), SESSION_ERROR);
  const unknown = friendlyError('duplicate key value violates unique constraint "bills_pkey" Key (id)=(secret)');
  assert.equal(unknown, GENERIC_ERROR);
  assert.ok(!unknown.includes("secret"));
});

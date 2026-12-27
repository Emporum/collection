import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";

// Reversing a payment is owner-only. The database enforces it (supabase/tests/sql/80_reversal_owner_only.sql); these checks make sure the
// app never grows a second door: the server action authorises before doing anything, and the only control lives on an owner-only page.
const root = new URL("../src/", import.meta.url).pathname;
const files: string[] = [];
(function walk(d: string) { for (const f of readdirSync(d)) { const p = join(d, f); statSync(p).isDirectory() ? walk(p) : /\.(ts|tsx)$/.test(f) && files.push(p); } })(root);
const read = (p: string) => readFileSync(p, "utf8");
const rel = (p: string) => p.slice(root.length);
const ACTIONS = join(root, "app/bills/[id]/actions.ts"), PAGE = join(root, "app/bills/[id]/page.tsx");

test("reversePayment checks requireOwner() as its very first statement, before reading input or calling the database", () => {
  const src = read(ACTIONS);
  const start = src.indexOf("export async function reversePayment");
  assert.ok(start >= 0, "reversePayment exists");
  const next = src.indexOf("export async function", start + 10);
  const body = src.slice(start, next < 0 ? undefined : next);
  assert.match(body, /\)\s*:\s*Promise<ActionState>\s*\{\s*await requireOwner\(\);/, "the first statement of the action is `await requireOwner();`");
  assert.ok(body.indexOf("requireOwner()") < body.indexOf("fd.get("), "authorisation runs before any form data is read");
  assert.ok(body.indexOf("requireOwner()") < body.indexOf("callRpc("), "authorisation runs before the database call");
  assert.match(src, /^"use server";/, "the file is a server-actions file");
  assert.match(src, /import \{ requireOwner \} from "@\/lib\/auth";/, "requireOwner comes from the shared auth module");
});

test("requireOwner refuses signed-out users, users without an active profile, and every non-owner role", () => {
  const auth = read(join(root, "lib/auth.ts"));
  assert.match(auth, /if \(!signedIn\) redirect\("\/login"\)/);
  assert.match(auth, /if \(!ctx \|\| !ctx\.active\) redirect\("\/no-access"\)/);
  assert.match(auth, /if \(ctx\.role !== role\) redirect\(elsewhere\)/);
  assert.match(auth, /export const requireOwner = \(\) => need\("owner"/);
});

test("nothing else in the app can call reverse_payment", () => {
  const callers = files.filter(f => read(f).includes("reverse_payment")).map(rel);
  assert.deepEqual(callers, ["app/bills/[id]/actions.ts"]);
});

test("the action is imported only by the owner-only bill page, which authorises before it renders the control", () => {
  const users = files.filter(f => /\breversePayment\b/.test(read(f))).map(rel).sort();
  assert.deepEqual(users, ["app/bills/[id]/actions.ts", "app/bills/[id]/page.tsx"]);
  const page = read(PAGE);
  assert.ok(!/^["']use client["']/m.test(page), "the page is a server component");
  const firstUse = page.indexOf("action={reversePayment}");
  assert.ok(firstUse > 0, "the page uses the action as a form action");
  assert.ok(page.indexOf("await requireOwner()") >= 0 && page.indexOf("await requireOwner()") < firstUse, "requireOwner() runs before the page can render the reversal form");
});

test("the visible reversal control exists only on that page (a salesperson screen can never show it)", () => {
  const withControl = files.filter(f => /Reverse this payment|Confirm reversal/.test(read(f))).map(rel);
  assert.deepEqual(withControl, ["app/bills/[id]/page.tsx"]);
  // Salesperson screens may DISPLAY that the owner reversed something ("Reversed by owner"); they must never offer or call a reversal.
  const mySales = files.filter(f => rel(f).startsWith("app/my/")).filter(f => /reversePayment|reverse_payment|Reverse this payment|Confirm reversal|<ActionForm action=\{reverse/.test(read(f))).map(rel);
  assert.deepEqual(mySales, [], "no salesperson (/my/**) file offers or calls a reversal");
});

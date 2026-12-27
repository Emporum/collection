import test from "node:test"; import assert from "node:assert/strict";
import { acceptInvitation, decideOrphan, type AdminPort, type ExistingUser } from "../src/lib/acceptInvitation.ts";
import { generateToken, hashToken } from "../src/lib/invitation.ts";

const INV = "inv-1", EMAIL = "nina@a.test", PW = "correct horse battery";
// In-memory fake that mirrors the database/Auth rules the orchestration depends on (exclusive claim, provenance-checked accept).
function fake(opts: { existing?: ExistingUser; acceptError?: string; failCreate?: boolean; hasProfileAfter?: boolean; slow?: boolean } = {}) {
  const calls: string[] = []; let claimed: string | null = null; let accepted = false; let users: { id: string; marker: string | null; has_profile: boolean; last_sign_in_at: string | null }[] =
    opts.existing ? [{ id: opts.existing.id, marker: opts.existing.created_by_invitation, has_profile: opts.existing.has_profile, last_sign_in_at: opts.existing.last_sign_in_at }] : [];
  const tick = () => (opts.slow ? new Promise(r => setTimeout(r, 5)) : Promise.resolve());
  const port: AdminPort = {
    async rpc(name, args) {
      calls.push(name); await tick();
      if (name === "claim_invitation") { if (accepted) return { data: { ok: false, code: "ACCEPTED" }, error: null }; if (claimed) return { data: { ok: false, code: "IN_PROGRESS" }, error: null };
        claimed = "nonce-" + calls.length; return { data: { ok: true, nonce: claimed, invitation_id: INV, email: EMAIL }, error: null }; }
      if (name === "release_claim") { if (claimed === args.p_nonce) claimed = null; return { data: null, error: null }; }
      if (name === "find_auth_user") { const u = users[0]; return { data: u ? { id: u.id, has_profile: u.has_profile || !!opts.hasProfileAfter && calls.filter(c => c === "find_auth_user").length > 1, created_by_invitation: u.marker, last_sign_in_at: u.last_sign_in_at } : null, error: null }; }
      if (name === "accept_invitation") { if (opts.acceptError) return { data: null, error: { message: opts.acceptError } }; if (args.p_nonce !== claimed) return { data: null, error: { message: "CLAIM_LOST" } };
        const u = users.find(x => x.id === args.p_user); if (!u || u.marker !== INV) return { data: null, error: { message: "ACCOUNT_NOT_CREATED_BY_INVITATION" } }; accepted = true; u.has_profile = true; return { data: { ok: true }, error: null }; }
      throw new Error("unexpected rpc " + name);
    },
    async createUser(a) { calls.push("createUser"); await tick(); if (opts.failCreate) return { id: null, error: "boom" }; const id = "user-" + (users.length + 1); users.push({ id, marker: a.invitationId, has_profile: false, last_sign_in_at: null }); return { id, error: null }; },
    async setPassword() { calls.push("setPassword"); return { error: null }; },
    async deleteUser(id) { calls.push("deleteUser"); users = users.filter(u => u.id !== id); return { error: null }; },
  };
  return { port, calls, users: () => users, claimed: () => claimed };
}
const tok = () => generateToken();

test("decideOrphan: only our own never-signed-in marked account may be reused; everything else is refused", () => {
  assert.equal(decideOrphan(null, INV), "create");
  assert.equal(decideOrphan({ id: "u", has_profile: false, created_by_invitation: INV, last_sign_in_at: null }, INV), "reuse");
  assert.equal(decideOrphan({ id: "u", has_profile: false, created_by_invitation: INV, last_sign_in_at: "2026-01-01" }, INV), "refuse");
  assert.equal(decideOrphan({ id: "u", has_profile: false, created_by_invitation: null, last_sign_in_at: null }, INV), "refuse");
  assert.equal(decideOrphan({ id: "u", has_profile: false, created_by_invitation: "other", last_sign_in_at: null }, INV), "refuse");
  assert.equal(decideOrphan({ id: "u", has_profile: true, created_by_invitation: INV, last_sign_in_at: null }, INV), "refuse");
});
test("happy path: claim, create a provenance-marked user, accept; no password reset, no delete", async () => {
  const f = fake(); const r = await acceptInvitation(f.port, tok(), PW, PW);
  assert.deepEqual(r, { ok: true, email: EMAIL });
  assert.deepEqual(f.calls, ["claim_invitation", "find_auth_user", "createUser", "accept_invitation"]);
  assert.equal(f.users()[0].marker, INV);
});
test("P0-4 pre-registered / unmarked orphan: refused, password NOT reset, account NOT deleted, claim released", async () => {
  const f = fake({ existing: { id: "attacker", has_profile: false, created_by_invitation: null, last_sign_in_at: "2026-11-01" } });
  const r = await acceptInvitation(f.port, tok(), PW, PW);
  assert.deepEqual(r, { ok: false, code: "CONFLICT" });
  for (const bad of ["setPassword", "deleteUser", "createUser", "accept_invitation"]) assert.ok(!f.calls.includes(bad), bad + " must not be called");
  assert.equal(f.users().length, 1, "the unrelated account is untouched"); assert.equal(f.claimed(), null);
});
test("an account that already has a role is never touched", async () => {
  const f = fake({ existing: { id: "owner", has_profile: true, created_by_invitation: null, last_sign_in_at: "2026-11-01" } });
  assert.deepEqual(await acceptInvitation(f.port, tok(), PW, PW), { ok: false, code: "CONFLICT" });
  assert.ok(!f.calls.includes("setPassword") && !f.calls.includes("deleteUser"));
});
test("our own unfinished earlier attempt (marked, never signed in) is reused with a password reset, then accepted", async () => {
  const f = fake({ existing: { id: "u9", has_profile: false, created_by_invitation: INV, last_sign_in_at: null } });
  assert.deepEqual(await acceptInvitation(f.port, tok(), PW, PW), { ok: true, email: EMAIL });
  assert.equal(f.calls.filter(c => c === "setPassword").length, 1); assert.ok(!f.calls.includes("createUser"));
});
test("marked orphan that has signed in is refused (a session may exist)", async () => {
  const f = fake({ existing: { id: "u9", has_profile: false, created_by_invitation: INV, last_sign_in_at: "2026-11-02" } });
  assert.deepEqual(await acceptInvitation(f.port, tok(), PW, PW), { ok: false, code: "CONFLICT" }); assert.ok(!f.calls.includes("setPassword"));
});
test("two simultaneous requests: exactly one succeeds, the other is IN_PROGRESS; one user created; no password overwrite", async () => {
  const f = fake({ slow: true }); const t = tok();
  const [a, b] = await Promise.all([acceptInvitation(f.port, t, PW, PW), acceptInvitation(f.port, t, "another password!", "another password!")]);
  const oks = [a, b].filter(r => r.ok).length; assert.equal(oks, 1);
  assert.ok([a, b].some(r => !r.ok && r.code === "IN_PROGRESS"));
  assert.equal(f.calls.filter(c => c === "createUser").length, 1); assert.ok(!f.calls.includes("setPassword")); assert.equal(f.users().length, 1);
});
test("after a successful acceptance the same link is dead (ACCEPTED -> INVALID) and nothing is created", async () => {
  const f = fake(); const t = tok(); await acceptInvitation(f.port, t, PW, PW);
  const before = f.calls.length; const r = await acceptInvitation(f.port, t, PW, PW);
  assert.deepEqual(r, { ok: false, code: "INVALID" }); assert.ok(!f.calls.slice(before).includes("createUser"));
});
test("losing the claim at accept time touches nothing (no delete of the user the other holder is using)", async () => {
  const f = fake({ acceptError: "CLAIM_LOST" }); const r = await acceptInvitation(f.port, tok(), PW, PW);
  assert.equal(r.ok, false); assert.ok(!f.calls.includes("deleteUser")); assert.ok(!f.calls.includes("release_claim")); assert.equal(f.users().length, 1);
});
test("other accept failure after creating the user: compensation deletes only that user, then releases the claim", async () => {
  const f = fake({ acceptError: "EMAIL_MISMATCH" }); const r = await acceptInvitation(f.port, tok(), PW, PW);
  assert.equal(r.ok, false); assert.equal(f.calls.filter(c => c === "deleteUser").length, 1); assert.equal(f.users().length, 0); assert.equal(f.claimed(), null);
});
test("compensation never deletes a user that gained a profile in the meantime", async () => {
  const f = fake({ acceptError: "SOMETHING", hasProfileAfter: true }); const r = await acceptInvitation(f.port, tok(), PW, PW);
  assert.equal(r.ok, false); assert.ok(!f.calls.includes("deleteUser")); assert.equal(f.users().length, 1);
});
test("user creation failure releases the claim and creates nothing", async () => {
  const f = fake({ failCreate: true }); assert.deepEqual(await acceptInvitation(f.port, tok(), PW, PW), { ok: false, code: "FAILED" }); assert.equal(f.claimed(), null);
});
test("bad token or bad password is rejected before any claim or Auth call", async () => {
  const f = fake();
  assert.deepEqual(await acceptInvitation(f.port, "short", PW, PW), { ok: false, code: "INVALID" });
  assert.deepEqual(await acceptInvitation(f.port, tok(), "short", "short"), { ok: false, code: "PASSWORD" });
  assert.deepEqual(await acceptInvitation(f.port, tok(), PW, PW + "x"), { ok: false, code: "PASSWORD" });
  assert.equal(f.calls.length, 0);
});
test("the raw token is never passed to the database, only its hash", async () => {
  const f = fake(); const seen: unknown[] = []; const orig = f.port.rpc; f.port.rpc = async (n, a) => { seen.push(a); return orig(n, a); };
  const t = tok(); await acceptInvitation(f.port, t, PW, PW);
  assert.ok(seen.every(a => !JSON.stringify(a).includes(t))); assert.ok(seen.some(a => JSON.stringify(a).includes(hashToken(t))));
});

import { hashToken, isWellFormedToken, passwordProblem } from "./invitation";

// Orchestration of invitation acceptance, separated from Next.js/Supabase so its decisions are unit-testable with a fake port.
// Safety properties (each one is a unit test):
//  * only the holder of the live database CLAIM may create/modify an Auth user or finish acceptance;
//  * an existing Auth user is NEVER modified unless it was created by this very invitation (provenance marker) and has never signed in;
//  * an unmarked account (pre-registered, unrelated, or belonging to someone else) is refused, not reset, not deleted, not linked;
//  * compensation only ever deletes the user this attempt created, only if it is still marked and still has no profile, and never after losing the claim.

export type ExistingUser = { id: string; has_profile: boolean; created_by_invitation: string | null; last_sign_in_at: string | null } | null;
export type OrphanDecision = "create" | "reuse" | "refuse";
export function decideOrphan(existing: ExistingUser, invitationId: string): OrphanDecision {
  if (!existing) return "create";
  if (existing.has_profile) return "refuse";
  if (existing.created_by_invitation === invitationId && !existing.last_sign_in_at) return "reuse";   // our own earlier, unfinished attempt
  return "refuse";
}

export interface AdminPort {
  rpc(name: string, args: Record<string, unknown>): Promise<{ data: any; error: { message: string } | null }>;
  createUser(a: { email: string; password: string; invitationId: string }): Promise<{ id: string | null; error: string | null }>;
  setPassword(id: string, password: string): Promise<{ error: string | null }>;
  deleteUser(id: string): Promise<{ error: string | null }>;
}
export type FailCode = "INVALID" | "IN_PROGRESS" | "CONFLICT" | "FAILED" | "PASSWORD";
export type Outcome = { ok: true; email: string } | { ok: false; code: FailCode };

export async function acceptInvitation(port: AdminPort, token: string, password: string, confirm: string): Promise<Outcome> {
  if (!isWellFormedToken(token)) return { ok: false, code: "INVALID" };
  if (passwordProblem(password, confirm)) return { ok: false, code: "PASSWORD" };           // before claiming: a typo must not burn the claim
  const hash = hashToken(token);

  const c = await port.rpc("claim_invitation", { p_token_hash: hash });
  if (c.error || !c.data) return { ok: false, code: "FAILED" };
  if (!c.data.ok) return { ok: false, code: c.data.code === "IN_PROGRESS" ? "IN_PROGRESS" : "INVALID" };
  const { nonce, invitation_id: invitationId, email } = c.data as { nonce: string; invitation_id: string; email: string };
  const release = async () => { try { await port.rpc("release_claim", { p_token_hash: hash, p_nonce: nonce }); } catch { /* claim expires by itself after 2 minutes */ } };

  const found = await port.rpc("find_auth_user", { p_email: email });
  if (found.error) { await release(); return { ok: false, code: "FAILED" }; }
  const decision = decideOrphan((found.data ?? null) as ExistingUser, invitationId);
  if (decision === "refuse") { await release(); return { ok: false, code: "CONFLICT" }; }

  let userId: string, created = false;
  if (decision === "create") {
    const r = await port.createUser({ email, password, invitationId });
    if (r.error || !r.id) { await release(); return { ok: false, code: "FAILED" }; }
    userId = r.id; created = true;
  } else {
    userId = (found.data as NonNullable<ExistingUser>).id;
    const r = await port.setPassword(userId, password);
    if (r.error) { await release(); return { ok: false, code: "FAILED" }; }
  }

  const acc = await port.rpc("accept_invitation", { p_token_hash: hash, p_user: userId, p_nonce: nonce });
  if (!acc.error && acc.data?.ok) return { ok: true, email };

  const lostClaim = !!acc.error && acc.error.message.includes("CLAIM_LOST");
  if (!lostClaim) {                                    // someone else owns the user now if the claim was lost: touch nothing
    if (created) {
      const again = await port.rpc("find_auth_user", { p_email: email });
      const u = (again.data ?? null) as ExistingUser;
      if (u && u.id === userId && !u.has_profile && u.created_by_invitation === invitationId) await port.deleteUser(userId);
    }
    await release();
  }
  return { ok: false, code: acc.error ? "FAILED" : "INVALID" };
}

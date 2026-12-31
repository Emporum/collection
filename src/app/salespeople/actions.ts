"use server";
import { requireOwner } from "@/lib/auth";
import { supabaseServer } from "@/lib/supabase";
import { supabaseAdmin } from "@/lib/supabaseAdmin";
import { callRpc, refresh } from "@/lib/rpc";
import { fail, failFrom, guard, succeed, type ActionState } from "@/lib/actionState";
import { allow } from "@/lib/rateLimit";
import { generateToken, hashToken, inviteLink } from "@/lib/invitation";
import { sendInvitationEmail } from "@/lib/email";
import { isEmail, isUuid } from "@/lib/validate";

const RELOAD = "Reload the page and try again.";
const str = (fd: FormData, k: string) => String(fd.get(k) ?? "");

export async function addSalesperson(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  const name = str(fd, "name").trim(); if (!name) return fail("Enter a name.");
  return callRpc("create_salesperson", { p_name: name }, { revalidate: ["/salespeople"], message: "Salesperson added." });
}
export async function renameSalesperson(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  if (!isUuid(str(fd, "id"))) return fail(RELOAD);
  return callRpc("rename_salesperson", { p_id: str(fd, "id"), p_name: str(fd, "name") }, { revalidate: ["/salespeople"], message: "Renamed." });
}
// Creates (or re-creates = resend) an invitation. The raw token exists only in memory and in the e-mailed link; the database stores its hash.
export async function invite(_prev: ActionState, fd: FormData): Promise<ActionState> {
  const ctx = await requireOwner();
  const email = str(fd, "email").trim().toLowerCase();
  if (!isEmail(email)) return fail("Enter a valid email address.");          // checked BEFORE anything is created
  return guard(async () => {
    if (!(await allow("invite", ctx.businessId, 30, 3600))) return fail("Too many invitations in the last hour. Try again later.");
    const sb = supabaseServer();
    let spId = str(fd, "salesperson"), created = false;
    if (spId && !isUuid(spId)) return fail(RELOAD);
    if (!spId) {                                                             // "select or create a salesperson record"
      const name = str(fd, "name").trim(); if (!name) return fail("Enter a name or choose a salesperson.");
      const { data, error } = await sb.rpc("create_salesperson", { p_name: name });
      if (error) return failFrom(error);
      spId = data as string; created = true; refresh("/salespeople");
    }
    const token = generateToken();
    const { error } = await sb.rpc("create_invitation", { p_salesperson: spId, p_email: email, p_token_hash: hashToken(token) });
    if (error) {
      const f = failFrom(error);
      return created && f && !f.ok ? fail(`${f.error} The salesperson record was created; choose it in the list and press Send invitation to retry.`) : f;
    }
    const { data: sp } = await sb.from("salespersons").select("name").eq("id", spId).maybeSingle();
    const { data: biz } = await sb.from("business_profiles").select("name").eq("id", ctx.businessId).maybeSingle();
    const appUrl = process.env.APP_URL;
    const missing = ["APP_URL", "RESEND_API_KEY", "EMAIL_FROM"].filter(n => !process.env[n]);
    if (missing.length) console.error("email_missing_config", missing.join(","));
    const res = appUrl ? await sendInvitationEmail(email, inviteLink(appUrl, token), sp?.name ?? "there", biz?.name ?? "Your business") : { sent: false as const, reason: "NOT_CONFIGURED" as const };
    refresh("/salespeople");
    if (!res.sent) return fail("The invitation was saved but the email could not be sent (email provider not configured or failed). Fix the configuration, then press Resend.");
    return succeed("Invitation sent.");
  });
}
export async function resend(prev: ActionState, fd: FormData): Promise<ActionState> {   // same RPC: it revokes the previous pending token and issues a fresh one
  return invite(prev, fd);
}
export async function revokeInvitation(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  if (!isUuid(str(fd, "id"))) return fail(RELOAD);
  return callRpc("revoke_invitation", { p_invitation: str(fd, "id"), p_reason: "revoked_by_owner" }, { revalidate: ["/salespeople"], message: "Invitation revoked." });
}
// Database deactivation is authoritative (immediate, fails closed on every call). Banning the Auth user is defence in depth.
async function setBan(userId: string | undefined, ban: boolean) {
  if (!userId || !process.env.SUPABASE_SERVICE_ROLE_KEY) return;
  try { await supabaseAdmin().auth.admin.updateUserById(userId, { ban_duration: ban ? "876000h" : "none" }); } catch { console.error("auth_ban_failed"); }
}
export async function deactivate(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  const id = str(fd, "id"); if (!isUuid(id)) return fail(RELOAD);
  return guard(async () => {
    const sb = supabaseServer();
    const { data: prof } = await sb.from("profiles").select("user_id").eq("salesperson_id", id).maybeSingle();
    const { error } = await sb.rpc("deactivate_salesperson", { p_id: id, p_reason: str(fd, "reason") || null });
    if (error) return failFrom(error);
    await setBan(prof?.user_id, true);
    refresh("/salespeople", "/assignments", "/dashboard");
    return succeed("Salesperson deactivated.");
  });
}
export async function reactivate(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  const id = str(fd, "id"); if (!isUuid(id)) return fail(RELOAD);
  return guard(async () => {
    const sb = supabaseServer();
    const { data: prof } = await sb.from("profiles").select("user_id").eq("salesperson_id", id).maybeSingle();
    const { error } = await sb.rpc("reactivate_salesperson", { p_id: id });
    if (error) return failFrom(error);
    await setBan(prof?.user_id, false);
    refresh("/salespeople");
    return succeed("Salesperson reactivated.");
  });
}

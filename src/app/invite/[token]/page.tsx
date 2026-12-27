import { supabaseAdmin } from "@/lib/supabaseAdmin";
import ActionForm from "@/components/ActionForm";
import { hashToken, isWellFormedToken } from "@/lib/invitation";
import { AuthFrame } from "@/components/layout/AuthFrame";
import SubmitButton from "@/components/SubmitButton";
import { acceptInvite } from "./actions";
export const dynamic = "force-dynamic";
export default async function Invite(props: { params: Promise<{ token: string }> }) {
  const params = await props.params;
  let info: { valid: boolean; email?: string; salesperson_name?: string; business_name?: string } | null = null;
  if (isWellFormedToken(params.token)) {
    try { info = (await supabaseAdmin().rpc("invitation_lookup", { p_token_hash: hashToken(params.token) })).data; } catch { info = null; }
  }
  // One generic message for every invalid state (expired / used / revoked / unknown) so links cannot be probed.
  if (!info?.valid) return (<AuthFrame><div className="card space-y-2"><h1 className="font-display text-xl font-semibold tracking-tight">Invitation unavailable</h1>
    <p className="text-sm text-muted-foreground">This invitation link is invalid, expired, or was already used. Ask your business owner to send a new one.</p></div></AuthFrame>);
  return (<AuthFrame><ActionForm action={acceptInvite} className="card space-y-4">
    <div className="space-y-1"><h1 className="font-display text-xl font-semibold tracking-tight">Join {info.business_name}</h1>
    <p className="text-sm text-muted-foreground">Hi {info.salesperson_name}. Create a password for <b className="text-foreground">{info.email}</b>.</p></div>
    <input type="hidden" name="token" value={params.token} />
    <label className="label-text block">Password<input name="password" type="password" minLength={10} maxLength={72} required autoComplete="new-password" className="input mt-1.5" /><span className="help-text mt-1 block font-normal">At least 10 characters.</span></label>
    <label className="label-text block">Confirm password<input name="confirm" type="password" minLength={10} maxLength={72} required autoComplete="new-password" className="input mt-1.5" /></label>
    <SubmitButton className="btn w-full" pendingLabel="Creating account…">Create account</SubmitButton></ActionForm></AuthFrame>);
}

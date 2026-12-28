"use server";
import { redirect } from "next/navigation";
import { supabaseAdmin } from "@/lib/supabaseAdmin";
import { supabaseServer } from "@/lib/supabase";
import { acceptInvitation, type AdminPort } from "@/lib/acceptInvitation";
import { fail, isControlFlow, type ActionState } from "@/lib/actionState";
import { loggableCode } from "@/lib/errors";

const MESSAGES = {
  PASSWORD: "Check the password: at least 10 characters and both entries must match.",
  IN_PROGRESS: "This invitation is being used right now. Wait a minute and try again.",
  CONFLICT: "An account with this email already exists and cannot be used with this invitation. Ask your business owner for help.",
  FAILED: "We could not create your account. Try again, or ask for a new invitation.",
  INVALID: "This invitation link is not valid.",
} as const;

// All decisions live in lib/acceptInvitation.ts (unit-tested). This file only adapts the Supabase admin client to that port.
export async function acceptInvite(_prev: ActionState, fd: FormData): Promise<ActionState> {
  const token = String(fd.get("token") ?? "");
  try {
    let admin: ReturnType<typeof supabaseAdmin>;
    try { admin = supabaseAdmin(); } catch { return fail(MESSAGES.FAILED); }
    const port: AdminPort = {
      rpc: async (name, args) => { const r = await admin.rpc(name, args); if (r.error) console.error("invite_rpc_error", name, loggableCode(r.error.message, r.error.code));
        return { data: r.data, error: r.error ? { message: r.error.message } : null }; },
      createUser: async ({ email, password, invitationId }) => {
        // app_metadata can only be written with the service key; it is the provenance marker accept_invitation requires.
        const r = await admin.auth.admin.createUser({ email, password, email_confirm: true, app_metadata: { collection_invitation: invitationId } });
        if (r.error) console.error("invite_create_user_error", r.error.status ?? "UNKNOWN");
        return { id: r.data?.user?.id ?? null, error: r.error ? r.error.message : null };
      },
      setPassword: async (id, password) => { const r = await admin.auth.admin.updateUserById(id, { password }); return { error: r.error ? r.error.message : null }; },
      deleteUser: async (id) => { const r = await admin.auth.admin.deleteUser(id); return { error: r.error ? r.error.message : null }; },
    };
    const password = String(fd.get("password") ?? "");
    const out = await acceptInvitation(port, token, password, String(fd.get("confirm") ?? ""));
    if (!out.ok) {
      if (out.code === "CONFLICT") console.error("INVITE_ACCOUNT_CONFLICT");     // no token, no email in logs
      return fail(MESSAGES[out.code]);
    }
    const { error: signErr } = await supabaseServer().auth.signInWithPassword({ email: out.email, password });
    redirect(signErr ? "/login" : "/my");
  } catch (e) {
    if (isControlFlow(e)) throw e;                    // the redirect above
    console.error("invite_exception", e instanceof Error ? e.name : typeof e);
    return fail(MESSAGES.FAILED);
  }
}

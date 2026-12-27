import "server-only";
import { createClient } from "@supabase/supabase-js";

// SERVER ONLY. The service-role key bypasses RLS. It is used for exactly three things:
// creating/linking the Auth user during invitation acceptance, banning/unbanning an account on (de)activation, and the two
// service_role-only database functions (invitation_lookup, accept_invitation, find_auth_user). Never import this from a client component.
export function supabaseAdmin() {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL, key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key) throw new Error("SUPABASE_SERVICE_ROLE_KEY is not configured");
  return createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
}

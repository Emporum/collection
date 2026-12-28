import { redirect } from "next/navigation";
import { cache } from "react";
import { supabaseServer } from "@/lib/supabase";
import { loggableCode } from "@/lib/errors";

export type Ctx = { userId: string; role: "owner" | "salesperson"; businessId: string; salespersonId: string | null; active: boolean; name: string | null };
export type Session = { signedIn: boolean; ctx: Ctx | null };

// The database decides who the caller is (whoami reads profiles + salespersons for auth.uid()). Nothing here trusts client values.
// `signedIn` and `ctx` are separate on purpose: a valid Auth user without a usable profile (never invited, unlinked, or a failed
// lookup) must see "no access", not be sent back to a login form that would accept the same credentials again.
async function readSession(): Promise<Session> {
  const sb = supabaseServer();
  const { data: { user } } = await sb.auth.getUser();           // validates the JWT with Supabase Auth (not just the cookie)
  if (!user) return { signedIn: false, ctx: null };
  const { data, error } = await sb.rpc("whoami");
  if (error) console.error("whoami_error", loggableCode(error.message, error.code));
  if (!data || (data.role !== "owner" && data.role !== "salesperson")) return { signedIn: true, ctx: null };   // no default role
  return { signedIn: true, ctx: { userId: data.user_id, role: data.role, businessId: data.business_id, salespersonId: data.salesperson_id ?? null,
    active: !!data.active, name: data.name ?? null } };
}
// Memoised for the duration of ONE request, so the root layout and the page's requireOwner()/requireSalesperson() share a single
// getUser + whoami round trip. `cache` is per request and per user; nothing is stored between requests, and the database is still
// asked on every request. Every role/active check below still runs on every call; only the lookup is shared.
export const getSession = cache(readSession);
export async function getCtx(): Promise<Ctx | null> { return (await getSession()).ctx; }

async function need(role: Ctx["role"], elsewhere: string): Promise<Ctx> {
  const { signedIn, ctx } = await getSession();
  if (!signedIn) redirect("/login");
  if (!ctx || !ctx.active) redirect("/no-access");
  if (ctx.role !== role) redirect(elsewhere);                   // safe redirect for the other role
  return ctx;
}
export const requireOwner = () => need("owner", "/my");
export const requireSalesperson = () => need("salesperson", "/dashboard");

export async function homeFor(): Promise<string> {
  const { signedIn, ctx } = await readSession();                 // deliberately NOT the memoised getSession: callers have just signed in
  if (!signedIn) return "/login";
  if (!ctx || !ctx.active) return "/no-access";
  return ctx.role === "owner" ? "/dashboard" : "/my";
}

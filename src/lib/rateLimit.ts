import "server-only";
import { createHash } from "node:crypto";
import { headers } from "next/headers";
import { supabaseAdmin } from "@/lib/supabaseAdmin";

// Database-backed, so it holds across serverless instances. It FAILS OPEN: a missing service key or a database hiccup must
// never stop a business from logging in. Supabase Auth's own limits remain the backstop (the anon key is public).
const keyOf = (scope: string, id: string) => `${scope}:${createHash("sha256").update(id).digest("hex")}`;

export async function clientIp(): Promise<string> {
  const h = await headers();   // trustworthy only behind a proxy that overwrites these (Vercel does)
  return h.get("x-real-ip") ?? h.get("x-forwarded-for")?.split(",")[0]?.trim() ?? "unknown";
}
export async function allow(scope: string, id: string, max: number, windowSeconds: number): Promise<boolean> {
  try {
    const { data, error } = await supabaseAdmin().rpc("consume_rate_limit", { p_key: keyOf(scope, id), p_max: max, p_window_seconds: windowSeconds });
    if (error) { console.error("rate_limit_unavailable", error.code ?? "UNKNOWN"); return true; }
    return data !== false;
  } catch { console.error("rate_limit_unavailable"); return true; }
}
export async function forget(scope: string, id: string): Promise<void> {
  try { await supabaseAdmin().rpc("reset_rate_limit", { p_key: keyOf(scope, id) }); } catch { /* the window expires by itself */ }
}

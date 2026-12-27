import { createServerClient } from "@supabase/ssr";
import { cookies } from "next/headers";
import { cache } from "react";
import { cookieOptions } from "./cookies";
// One Supabase client per request (React `cache` is scoped to a single server request, never shared between users or requests).
// Sharing it means the layout, the page and its queries use the same in-memory session, so the access token is refreshed at most
// once per request instead of once per call site. Outside a render (route handlers, middleware) `cache` simply calls through.
export const supabaseServer = cache(() => {
  const store = cookies();                     // a promise in Next 15; awaited inside the async adapters
  return createServerClient(process.env.NEXT_PUBLIC_SUPABASE_URL!, process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!, {
    cookieOptions,
    cookies: {
      getAll: async () => (await store).getAll(),
      setAll: async (list: { name: string; value: string; options?: any }[]) => { try { const s = await store; list.forEach((c: { name: string; value: string; options?: any }) => s.set(c.name, c.value, c.options)); } catch { /* server component */ } },
    },
  });
});

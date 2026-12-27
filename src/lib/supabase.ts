import { createServerClient } from "@supabase/ssr";
import { cookies } from "next/headers";
import { cache } from "react";
// One Supabase client per request (React `cache` is scoped to a single server request, never shared between users or requests).
// Sharing it means the layout, the page and its queries use the same in-memory session, so the access token is refreshed at most
// once per request instead of once per call site. Outside a render (route handlers, middleware) `cache` simply calls through.
export const supabaseServer = cache(() => {
  const store = cookies();
  return createServerClient(process.env.NEXT_PUBLIC_SUPABASE_URL!, process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!, {
    cookies: {
      getAll: () => store.getAll(),
      setAll: (list: { name: string; value: string; options?: any }[]) => { try { list.forEach((c: { name: string; value: string; options?: any }) => store.set(c.name, c.value, c.options)); } catch { /* server component */ } },
    },
  });
});

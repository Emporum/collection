import { createServerClient } from "@supabase/ssr";
import { NextResponse, type NextRequest } from "next/server";
import { cookieOptions } from "@/lib/cookies";
export async function middleware(req: NextRequest) {
  let res = NextResponse.next({ request: req });
  const sb = createServerClient(process.env.NEXT_PUBLIC_SUPABASE_URL!, process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!, {
    cookieOptions,
    cookies: {
      getAll: () => req.cookies.getAll(),
      setAll: (list: { name: string; value: string; options?: any }[]) => { list.forEach((c: { name: string; value: string }) => req.cookies.set(c.name, c.value)); res = NextResponse.next({ request: req }); list.forEach((c: { name: string; value: string; options?: any }) => res.cookies.set(c.name, c.value, c.options)); },
    },
  });
  const { data: { user } } = await sb.auth.getUser();
  // Authentication only. Role/business/active checks happen in requireOwner()/requireSalesperson() and, authoritatively, in the database.
  const path = req.nextUrl.pathname, isPublic = path.startsWith("/login") || path.startsWith("/invite/");
  if (!user && !isPublic) return NextResponse.redirect(new URL("/login", req.url));
  return res;
}
// Static files never need an auth round trip. Pages and route handlers (none of which end in these extensions) are all still covered.
export const config = { matcher: ["/((?!_next|favicon.ico|manifest\\.webmanifest$|.*\\.(?:png|jpe?g|gif|webp|avif|svg|ico|txt|xml|woff2?|ttf|otf)$).*)"] };

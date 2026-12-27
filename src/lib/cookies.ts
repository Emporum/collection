// The session is only ever read on the server (there is no browser Supabase client), so the cookie can be hidden from scripts.
export const cookieOptions = { httpOnly: true, secure: process.env.NODE_ENV === "production", sameSite: "lax" as const, path: "/" };

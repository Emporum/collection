import { NextResponse } from "next/server";
import { supabaseServer } from "@/lib/supabase";
export async function POST(req: Request) { await supabaseServer().auth.signOut(); return NextResponse.redirect(new URL("/login", req.url), 303); }

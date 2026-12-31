import { redirect } from "next/navigation";
import { AlertTriangle } from "lucide-react";
import { supabaseServer } from "@/lib/supabase";
import { allow, clientIp, forget } from "@/lib/rateLimit";
import { isEmail } from "@/lib/validate";
import { homeFor } from "@/lib/auth";
import { AuthFrame } from "@/components/layout/AuthFrame";
import SubmitButton from "@/components/SubmitButton";
async function login(fd: FormData) {
  "use server";
  const email = String(fd.get("email") ?? "").trim().toLowerCase(), password = String(fd.get("password") ?? "");
  if (!isEmail(email) || !password || password.length > 200) { console.error("login_invalid_input"); redirect("/login?error=1"); }
  const ip = await clientIp(), who = `${email}|${ip}`;
  // Per account+address (so a stranger cannot lock the owner out from elsewhere) and a looser per-address ceiling.
  if (!(await allow("login", who, 10, 900)) || !(await allow("login-ip", ip, 100, 900))) redirect("/login?error=limit");
  const { error } = await supabaseServer().auth.signInWithPassword({ email, password });
  if (error) { console.error("login_error", error.status, error.message, process.env.NEXT_PUBLIC_SUPABASE_URL); redirect("/login?error=1"); }
  await forget("login", who);
  redirect(await homeFor());
}
export default async function Login(props: { searchParams: Promise<{ error?: string }> }) {
  const searchParams = await props.searchParams;
  return (<AuthFrame><form action={login} className="card space-y-4">
    <div className="space-y-1"><h1 className="font-display text-xl font-semibold tracking-tight">Log in</h1><p className="text-sm text-muted-foreground">Use the email and password for your Collection account.</p></div>
    {searchParams.error && <p role="alert" className="flex items-start gap-2 rounded-lg border border-destructive/30 bg-destructive/10 p-3 text-sm font-medium text-destructive"><AlertTriangle className="mt-0.5 h-4 w-4 shrink-0" aria-hidden="true" />{searchParams.error === "limit" ? "Too many attempts. Wait 15 minutes and try again." : "Email or password is incorrect."}</p>}
    <label className="label-text block">Email<input name="email" type="email" required autoFocus autoComplete="email" className="input mt-1.5" /></label>
    <label className="label-text block">Password<input name="password" type="password" required autoComplete="current-password" className="input mt-1.5" /></label>
    <SubmitButton className="btn w-full" pendingLabel="Logging in…">Log in</SubmitButton></form></AuthFrame>);
}

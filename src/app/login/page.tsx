import { redirect } from "next/navigation";
import { AlertTriangle } from "lucide-react";
import { supabaseServer } from "@/lib/supabase";
import { homeFor } from "@/lib/auth";
import { AuthFrame } from "@/components/layout/AuthFrame";
import SubmitButton from "@/components/SubmitButton";
async function login(fd: FormData) {
  "use server";
  const { error } = await supabaseServer().auth.signInWithPassword({ email: String(fd.get("email")), password: String(fd.get("password")) });
  if (error) redirect("/login?error=1");
  redirect(await homeFor());
}
export default function Login({ searchParams }: { searchParams: { error?: string } }) {
  return (<AuthFrame><form action={login} className="card space-y-4">
    <div className="space-y-1"><h1 className="font-display text-xl font-semibold tracking-tight">Log in</h1><p className="text-sm text-muted-foreground">Use the email and password for your Collection account.</p></div>
    {searchParams.error && <p role="alert" className="flex items-start gap-2 rounded-lg border border-destructive/30 bg-destructive/10 p-3 text-sm font-medium text-destructive"><AlertTriangle className="mt-0.5 h-4 w-4 shrink-0" aria-hidden="true" />Email or password is incorrect.</p>}
    <label className="label-text block">Email<input name="email" type="email" required autoComplete="email" className="input mt-1.5" /></label>
    <label className="label-text block">Password<input name="password" type="password" required autoComplete="current-password" className="input mt-1.5" /></label>
    <SubmitButton className="btn w-full" pendingLabel="Logging in…">Log in</SubmitButton></form></AuthFrame>);
}

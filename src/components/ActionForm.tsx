"use client";
import { useActionState, useEffect, useRef, useState, type ReactNode } from "react";
import { useFormStatus } from "react-dom";
import { CheckCircle2, Loader2 } from "lucide-react";
import { toast } from "sonner";
import type { ActionState } from "@/lib/actionState";

// Marks the form busy while its action runs (the CSS in globals.css dims its buttons) without changing the layout of its children.
// It also reports the state to assistive technology and shows a small "Saving…" line so a slow connection never looks like nothing happened.
function PendingFlag() {
  const { pending } = useFormStatus();
  const ref = useRef<HTMLSpanElement>(null);
  useEffect(() => { const f = ref.current?.closest("form"); if (f) { f.dataset.pending = String(pending); f.setAttribute("aria-busy", String(pending)); } }, [pending]);
  return (<span ref={ref} className={pending ? "col-span-full flex w-full basis-full items-center gap-1.5 text-xs text-muted-foreground" : "hidden"} role="status" aria-live="polite">
    {pending && <><Loader2 className="h-3.5 w-3.5 animate-spin" aria-hidden="true" />Saving…</>}</span>);
}

type Props = { action: (prev: ActionState, fd: FormData) => Promise<ActionState>; children: ReactNode; className?: string; resetOnSuccess?: boolean };

// A form whose server action RETURNS its outcome. Errors appear inline (role="alert") next to what the person typed and as a toast;
// success is a toast plus a short inline confirmation. A second submit while the first is still running is ignored, so a double-click
// or a second Enter can never repeat a non-idempotent action.
export default function ActionForm({ action, children, className, resetOnSuccess = false }: Props) {
  // The toast is raised by the action wrapper, not an effect: a successful action often removes its own row (verify,
  // resolve), which unmounts this form before any effect could run.
  const [state, formAction] = useActionState(async (prev: ActionState, fd: FormData) => {
    const r = await action(prev, fd);
    if (r?.ok) toast.success(r.message ?? "Saved.");
    else if (r) toast.error(r.error, { id: `action-error-${r.at}` });
    return r;
  }, null);
  const busy = useRef(false);
  const form = useRef<HTMLFormElement>(null);
  const [saved, setSaved] = useState<string | null>(null);
  // React 19 calls form.reset() after every action, which would wipe what the person typed when the save FAILED.
  // Resets are cancelled (natively: React's own events are off while it commits) except the one asked for below.
  const allowReset = useRef(false);
  useEffect(() => {
    const f = form.current;
    const onReset = (e: Event) => { if (!allowReset.current) e.preventDefault(); };
    f?.addEventListener("reset", onReset);
    return () => f?.removeEventListener("reset", onReset);
  }, []);
  useEffect(() => {
    if (!state) return;
    busy.current = false;
    if (state.ok) {
      if (resetOnSuccess) { allowReset.current = true; form.current?.reset(); allowReset.current = false; }
      setSaved(state.message ?? "Saved.");
      const t = setTimeout(() => setSaved(null), 5000);
      return () => clearTimeout(t);
    }
    setSaved(null);
  }, [state, resetOnSuccess]);
  return (<form ref={form} action={formAction} className={className} onSubmit={e => { if (busy.current) { e.preventDefault(); return; } busy.current = true; setSaved(null); }}>
    <PendingFlag />
    {children}
    {saved && <p className="col-span-full flex w-full basis-full items-center gap-1.5 text-sm text-success"><CheckCircle2 className="h-4 w-4 shrink-0" aria-hidden="true" />{saved}</p>}
    {state && !state.ok && <p role="alert" className="col-span-full w-full basis-full text-sm font-medium text-destructive">{state.error}</p>}
  </form>);
}

"use client";
import { useEffect, useRef, useState, type ReactNode } from "react";
import { useFormState, useFormStatus } from "react-dom";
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
  const [state, formAction] = useFormState(action, null);
  const busy = useRef(false);
  const form = useRef<HTMLFormElement>(null);
  const [saved, setSaved] = useState<string | null>(null);
  useEffect(() => {
    if (!state) return;
    busy.current = false;
    if (state.ok) {
      if (resetOnSuccess) form.current?.reset();
      const msg = state.message ?? "Saved.";
      toast.success(msg);
      setSaved(msg);
      const t = setTimeout(() => setSaved(null), 5000);
      return () => clearTimeout(t);
    }
    setSaved(null);
    toast.error(state.error, { id: `action-error-${state.at}` });
  }, [state, resetOnSuccess]);
  return (<form ref={form} action={formAction} className={className} onSubmit={e => { if (busy.current) { e.preventDefault(); return; } busy.current = true; setSaved(null); }}>
    <PendingFlag />
    {children}
    {saved && <p className="col-span-full flex w-full basis-full items-center gap-1.5 text-sm text-success"><CheckCircle2 className="h-4 w-4 shrink-0" aria-hidden="true" />{saved}</p>}
    {state && !state.ok && <p role="alert" className="col-span-full w-full basis-full text-sm font-medium text-destructive">{state.error}</p>}
  </form>);
}

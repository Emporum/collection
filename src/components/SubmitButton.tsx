"use client";
import { Loader2 } from "lucide-react";
import { useFormStatus } from "react-dom";

/** A submit button that shows a spinner and disables itself while its (server-action) form is submitting. */
export default function SubmitButton({ children, pendingLabel, className = "btn" }: { children: React.ReactNode; pendingLabel?: string; className?: string }) {
  const { pending } = useFormStatus();
  return <button type="submit" disabled={pending} aria-disabled={pending} className={className}>{pending && <Loader2 className="h-4 w-4 animate-spin" aria-hidden="true" />}{pending ? pendingLabel ?? children : children}</button>;
}

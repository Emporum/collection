"use client";
import Link from "next/link";
import { useEffect } from "react";
import { RotateCcw } from "lucide-react";

// Safety net for anything a page throws while rendering. Server actions return their errors inline (see ActionForm), so this should
// only appear for genuinely unexpected failures.
export default function RouteError({ error, reset }: { error: Error & { digest?: string }; reset: () => void }) {
  useEffect(() => { console.error("route_error", error.digest ?? "no-digest"); }, [error]);
  return (<div role="alert" className="card mx-auto mt-16 max-w-md space-y-3">
    <h1 className="font-display text-xl font-semibold tracking-tight">This page could not be loaded</h1>
    <p className="text-sm text-muted-foreground">Something went wrong on our side. If you were saving something, open the list and check whether it was saved before you try again.</p>
    {error.digest && <p className="text-xs tabular-nums text-muted-foreground">Reference: {error.digest}</p>}
    <div className="flex gap-2"><button className="btn" onClick={() => reset()}><RotateCcw className="h-4 w-4" aria-hidden="true" />Try again</button><Link className="btn-ghost" href="/">Go to start</Link></div></div>);
}

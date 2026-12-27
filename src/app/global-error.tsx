"use client";
import { useEffect } from "react";
import "./globals.css";

// Last resort: replaces the root layout, so it carries its own <html>/<body>. It has no theme provider, so it follows the system theme.
export default function GlobalError({ error, reset }: { error: Error & { digest?: string }; reset: () => void }) {
  useEffect(() => { console.error("global_error", error.digest ?? "no-digest"); }, [error]);
  return (<html lang="en"><body className="font-sans"><div role="alert" className="card mx-auto mt-16 max-w-md space-y-3">
    <h1 className="font-display text-xl font-semibold tracking-tight">Collection is unavailable right now</h1>
    <p className="text-sm text-muted-foreground">Please try again in a moment.{error.digest ? ` (Reference: ${error.digest})` : ""}</p>
    <button className="btn" onClick={() => reset()}>Try again</button></div></body></html>);
}

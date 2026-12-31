"use client";
import * as React from "react";
import { Download, X } from "lucide-react";
import { Button } from "@/components/ui/button";

type InstallEvent = Event & { prompt(): Promise<void>; userChoice: Promise<{ outcome: "accepted" | "dismissed" }> };

const DISMISSED_KEY = "collection:install-dismissed";

// Chrome fires beforeinstallprompt once per page load, often before the salesperson has reached /my (for example on /login).
// So it is caught here at module level, and the root layout renders <InstallPromptCapture/> to load this module everywhere.
let deferred: InstallEvent | null = null;
const listeners = new Set<() => void>();
function setDeferred(e: InstallEvent | null) { deferred = e; listeners.forEach(f => f()); }
if (typeof window !== "undefined") {
  window.addEventListener("beforeinstallprompt", e => { e.preventDefault(); setDeferred(e as InstallEvent); });
  window.addEventListener("appinstalled", () => setDeferred(null));
}
const subscribe = (f: () => void) => { listeners.add(f); return () => { listeners.delete(f); }; };

export function InstallPromptCapture() { return null; }

function isStandalone() {
  return window.matchMedia("(display-mode: standalone)").matches || (navigator as { standalone?: boolean }).standalone === true;
}
function isIosSafari() {
  const ua = navigator.userAgent;
  const ios = /iPad|iPhone|iPod/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1);   // iPadOS reports itself as a Mac
  return ios && /Version\/.*Safari/.test(ua) && !/CriOS|FxiOS|EdgiOS/.test(ua);
}

export function InstallBanner() {
  const event = React.useSyncExternalStore(subscribe, () => deferred, () => null);
  // Starts hidden, so the server render and the first client render match.
  const [allowed, setAllowed] = React.useState(false);
  const [ios, setIos] = React.useState(false);

  React.useEffect(() => {
    let dismissed = false;
    try { dismissed = localStorage.getItem(DISMISSED_KEY) === "1"; } catch { /* storage blocked: show it */ }
    setAllowed(!dismissed && !isStandalone());
    setIos(isIosSafari());
  }, []);

  if (!allowed || (!event && !ios)) return null;

  function dismiss() {
    try { localStorage.setItem(DISMISSED_KEY, "1"); } catch { /* hidden for this visit only */ }
    setAllowed(false);
  }
  async function install() {
    if (!event) return;
    setDeferred(null);                       // the browser allows each event to be used once
    await event.prompt();
    await event.userChoice;
  }

  return (
    <aside aria-label="Install app" className="card mb-4 flex items-center gap-3 !p-3 text-sm print:hidden">
      <Download className="h-4 w-4 shrink-0 text-primary" aria-hidden="true" />
      {event
        ? <><p className="min-w-0 flex-1 font-semibold">Open Collection from your home screen</p><Button type="button" size="sm" onClick={install}>Install App</Button></>
        : <p className="min-w-0 flex-1"><span className="font-semibold">Install App:</span> Share → Add to Home Screen</p>}
      <Button type="button" variant="ghost" size="icon" aria-label="Dismiss install banner" onClick={dismiss}><X className="h-4 w-4" /></Button>
    </aside>
  );
}

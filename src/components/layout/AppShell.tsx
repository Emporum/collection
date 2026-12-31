"use client";
import * as React from "react";
import { usePathname } from "next/navigation";
import { PageSkeleton, shapeFor } from "@/components/shared/Skeleton";
import { LogOut, Menu } from "lucide-react";
import { Wordmark } from "@/components/brand/Wordmark";
import { NavList } from "@/components/layout/NavList";
import { MobileTabBar } from "@/components/layout/MobileTabBar";
import { ThemeToggle } from "@/components/layout/ThemeToggle";
import { Button } from "@/components/ui/button";
import { Sheet, SheetContent, SheetDescription, SheetTitle, SheetTrigger } from "@/components/ui/sheet";
import { CREATOR_NAME, PRODUCT_NAME, getEmporumUrl } from "@/lib/brand";
import type { NavItem, Role } from "@/lib/nav";

function initials(name: string | null) {
  const p = (name ?? "").trim().split(/\s+/).filter(Boolean);
  return ((p[0]?.[0] ?? "") + (p.length > 1 ? p[p.length - 1]![0]! : "")).toUpperCase() || "•";
}

function LogoutForm({ children, className }: { children: React.ReactNode; className?: string }) {
  // POST to the existing /logout route; unchanged behaviour.
  return <form action="/logout" method="post" className={className}>{children}</form>;
}

/**
 * Desktop: fixed-width sidebar + sticky top bar. Mobile: owners get a hamburger drawer (ten sections do not fit a tab bar);
 * field salespeople get a bottom tab bar (their screens are all under /my/**). The role and items come from the server layout,
 * which read them from the database; this component only presents them.
 */
export function AppShell({ role, name, items, children }: { role: Role; name: string | null; items: NavItem[]; children: React.ReactNode }) {
  const pathname = usePathname();
  const [open, setOpen] = React.useState(false);
  // Not redundant with the links' onNavigate: it also closes the drawer when the path changes without a click (browser Back/Forward, swipe-back).
  React.useEffect(() => { setOpen(false); }, [pathname]);
  const isSales = role === "salesperson";
  // Skeleton while a menu navigation is in flight. Plain state on purpose: route-level loading.tsx is banned (tests/release.test.ts).
  const [going, setGoing] = React.useState<string | null>(null);
  React.useEffect(() => { setGoing(null); }, [pathname]);
  React.useEffect(() => { if (!going) return; const t = setTimeout(() => setGoing(null), 10000); return () => clearTimeout(t); }, [going]);
  const go = (href: string) => { if (href !== pathname) setGoing(href); };
  const cta = undefined;   // the primary action lives in each page header (Add bill on Dashboard and Bills)

  return (
    <div className="flex min-h-screen min-h-dvh">   {/* dvh follows the phone's collapsing address bar; min-h-screen is the fallback where dvh is unsupported */}
      <a href="#content" className="sr-only z-[60] rounded-full bg-primary px-4 py-2 text-sm font-semibold text-primary-foreground focus:not-sr-only focus:fixed focus:left-3 focus:top-3">Skip to content</a>

      <aside className="sticky top-0 hidden h-screen pt-[env(safe-area-inset-top)] print:hidden w-60 shrink-0 flex-col border-r border-border bg-card/60 md:flex">
        <div className="flex h-16 items-center border-b border-border px-5 text-sm"><Wordmark /></div>
        <NavList items={items} pathname={pathname} onGo={go} cta={cta} />
        <div className="border-t border-border p-3">
          <div className="mb-2 flex items-center gap-2.5 px-1">
            <span aria-hidden="true" className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-primary/15 text-xs font-bold text-primary">{initials(name)}</span>
            <div className="min-w-0 text-xs"><p className="truncate font-semibold">{name ?? "Signed in"}</p><p className="text-muted-foreground">{isSales ? "Salesperson" : "Owner"}</p></div>
          </div>
          <LogoutForm><button className="btn-ghost w-full"><LogOut className="h-4 w-4" aria-hidden="true" />Log out</button></LogoutForm>
        </div>
      </aside>

      <div className="flex min-w-0 flex-1 flex-col">
        <header className="sticky top-0 z-30 flex h-[calc(4rem+env(safe-area-inset-top))] pt-[env(safe-area-inset-top)] print:hidden items-center justify-between gap-3 border-b border-border bg-background/95 px-4 md:px-6">
          <div className="flex items-center gap-2 text-sm">
            {!isSales && items.length > 0 && (
              <Sheet open={open} onOpenChange={setOpen}>
                <SheetTrigger asChild><Button variant="ghost" size="icon" className="md:hidden" aria-label="Open navigation menu"><Menu className="h-5 w-5" /></Button></SheetTrigger>
                <SheetContent side="left" className="p-0">
                  <SheetTitle className="sr-only">Navigation</SheetTitle>
                  <SheetDescription className="sr-only">Browse Collection sections</SheetDescription>
                  <div className="flex h-16 items-center border-b border-border px-5 text-sm"><Wordmark /></div>
                  <NavList items={items} pathname={pathname} onNavigate={() => setOpen(false)} onGo={go} touch cta={cta} />
                  <div className="border-t border-border p-3"><LogoutForm><button className="btn-ghost min-h-11 w-full"><LogOut className="h-4 w-4" aria-hidden="true" />Log out</button></LogoutForm></div>
                </SheetContent>
              </Sheet>
            )}
            <span className={isSales ? "md:hidden" : "hidden"}><Wordmark credit={false} /></span>
          </div>
          <div className="flex items-center gap-1">
            <ThemeToggle />
            {isSales && <LogoutForm className="md:hidden"><Button type="submit" variant="ghost" size="icon" aria-label="Log out"><LogOut className="h-4 w-4" /></Button></LogoutForm>}
            <span aria-hidden="true" className="ml-1 flex h-8 w-8 items-center justify-center rounded-full bg-primary/15 text-xs font-bold text-primary md:hidden">{initials(name)}</span>
          </div>
        </header>

        <main id="content" tabIndex={-1} className={`flex-1 print:p-0 p-4 outline-none md:p-6 ${isSales ? "pb-28 md:pb-6" : ""}`}><div className="mx-auto w-full max-w-6xl">{going && <PageSkeleton shape={shapeFor(going)} />}<div className={going ? "hidden" : undefined}>{children}</div></div></main>

        <footer className={`px-4 pb-4 print:hidden text-xs text-muted-foreground md:px-6 ${isSales ? "hidden md:block" : "pb-6 md:pb-4"}`}>
          <div className="mx-auto w-full max-w-6xl">{PRODUCT_NAME} <span aria-hidden="true">·</span> Built by{" "}
            <a href={getEmporumUrl()} target="_blank" rel="noopener noreferrer" aria-label={`${CREATOR_NAME} (opens in a new tab)`} className="rounded-sm font-semibold text-foreground underline decoration-muted-foreground/60 underline-offset-4 hover:text-primary hover:decoration-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring">{CREATOR_NAME}</a></div>
        </footer>
      </div>

      {isSales && <MobileTabBar items={items} pathname={pathname} onGo={go} />}
    </div>
  );
}

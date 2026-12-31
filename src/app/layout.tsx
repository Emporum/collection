import type { Viewport } from "next";
import { Toaster } from "sonner";
import { getCtx } from "@/lib/auth";
import { navFor } from "@/lib/nav";
import { ThemeProvider } from "@/components/layout/ThemeProvider";
import { AppShell } from "@/components/layout/AppShell";
import { InstallPromptCapture } from "@/components/pwa/InstallBanner";
// Self-hosted variable font (one file per script subset covers weights 200-800): the build never depends on reaching Google Fonts,
// and the browser downloads only the subsets a page uses instead of five separate weight files.
import "@fontsource-variable/manrope";
import "@fontsource-variable/bricolage-grotesque";
import "./globals.css";
export const metadata = { title: "Collection", description: "Bill collection tracker", robots: { index: false, follow: false },
  appleWebApp: { capable: true, statusBarStyle: "black-translucent" as const, title: "Collection" },
  other: { "apple-mobile-web-app-capable": "yes" } };   // Next 15 emits only the unprefixed name; iOS still reads this one
// themeColor is the dark --background token. viewportFit "cover" lets the safe-area insets work on notched phones.
export const viewport: Viewport = { themeColor: "#10100f", viewportFit: "cover" };
export const dynamic = "force-dynamic";
export default async function Root({ children }: { children: React.ReactNode }) {
  const ctx = await getCtx();                       // role comes from the database, never from the client
  const items = ctx ? navFor(ctx.role, ctx.active) : [];
  return (<html lang="en" suppressHydrationWarning><body className="font-sans">
    <ThemeProvider attribute="class" defaultTheme="system" enableSystem disableTransitionOnChange>
      {ctx ? <AppShell role={ctx.role} name={ctx.name} items={items}>{children}</AppShell> : children}
      <InstallPromptCapture />
      <Toaster position="top-right" mobileOffset={{ top: "calc(env(safe-area-inset-top) + 16px)" }} richColors closeButton toastOptions={{ classNames: { toast: "!bg-card !text-card-foreground !border-border !rounded-xl" } }} />
    </ThemeProvider></body></html>);
}

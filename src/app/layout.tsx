import type { Viewport } from "next";
import { Toaster } from "sonner";
import { getCtx } from "@/lib/auth";
import { navFor } from "@/lib/nav";
import { ThemeProvider } from "@/components/layout/ThemeProvider";
import { AppShell } from "@/components/layout/AppShell";
// Self-hosted variable font (one file per script subset covers weights 200-800): the build never depends on reaching Google Fonts,
// and the browser downloads only the subsets a page uses instead of five separate weight files.
import "@fontsource-variable/manrope";
import "./globals.css";
export const metadata = { title: "Collection", description: "Bill collection tracker", robots: { index: false, follow: false } };
export const viewport: Viewport = { themeColor: [{ media: "(prefers-color-scheme: light)", color: "#f1eee7" }, { media: "(prefers-color-scheme: dark)", color: "#10100f" }] };
export const dynamic = "force-dynamic";
export default async function Root({ children }: { children: React.ReactNode }) {
  const ctx = await getCtx();                       // role comes from the database, never from the client
  const items = ctx ? navFor(ctx.role, ctx.active) : [];
  return (<html lang="en" suppressHydrationWarning><body className="font-sans">
    <ThemeProvider attribute="class" defaultTheme="system" enableSystem disableTransitionOnChange>
      {ctx ? <AppShell role={ctx.role} name={ctx.name} items={items}>{children}</AppShell> : children}
      <Toaster position="top-right" richColors closeButton toastOptions={{ classNames: { toast: "!bg-card !text-card-foreground !border-border !shadow-soft-lg !rounded-xl" } }} />
    </ThemeProvider></body></html>);
}

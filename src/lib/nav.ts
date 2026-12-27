// Navigation model shared by the server layout and the client AppShell. Pure data (no React) so it is unit-testable and so the
// server can hand it to client components: icons are referenced by name and resolved in the client (components/layout/icons.ts).
export type IconName = "dashboard" | "bills" | "assignments" | "collections" | "verification" | "handovers" | "salespeople" | "reports" | "archive" | "history" | "wallet" | "routes";
export type NavItem = { href: string; label: string; short?: string; icon: IconName; also?: string[] };   // `also`: extra path prefixes that belong to this item
export type Role = "owner" | "salesperson";

export const OWNER_NAV: NavItem[] = [
  { href: "/dashboard", label: "Dashboard", icon: "dashboard" },
  { href: "/bills", label: "Bills", icon: "bills" },
  { href: "/assignments", label: "Assignments", icon: "assignments" },
  { href: "/routes", label: "Routes", icon: "routes" },
  { href: "/collections", label: "Collections", icon: "collections" },
  { href: "/verification", label: "Verification", icon: "verification" },
  { href: "/handovers", label: "Handovers", icon: "handovers" },
  { href: "/salespeople", label: "Salespeople", icon: "salespeople" },
  { href: "/reports", label: "Reports", icon: "reports" },
  { href: "/archive", label: "Paid Bills Archive", short: "Archive", icon: "archive" },
];

export const SP_NAV: NavItem[] = [
  { href: "/my", label: "Dashboard & bills", short: "Bills", icon: "dashboard", also: ["/my/collect"] },
  { href: "/my/history", label: "Collection history", short: "History", icon: "history" },
  { href: "/my/routes", label: "Routes", short: "Routes", icon: "routes" },
  { href: "/my/handovers", label: "Handover history", short: "Handovers", icon: "handovers" },
];

export function navFor(role: Role, active: boolean): NavItem[] {
  if (!active) return [];
  if (role === "owner") return OWNER_NAV;
  return SP_NAV;
}

/** The item the current path belongs to: the longest matching prefix wins, so /my/history never lights up "/my". */
export function activeHref(items: readonly NavItem[], pathname: string | null | undefined): string | null {
  if (!pathname) return null;
  let best: { href: string; len: number } | null = null;
  for (const it of items) {
    for (const p of [it.href, ...(it.also ?? [])]) {
      const hit = pathname === p || pathname.startsWith(p + "/");
      if (hit && (!best || p.length > best.len)) best = { href: it.href, len: p.length };
    }
  }
  return best?.href ?? null;
}

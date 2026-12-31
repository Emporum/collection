import Link from "next/link";
import { Plus } from "lucide-react";
import { cn } from "@/lib/utils";
import { activeHref, type NavItem } from "@/lib/nav";
import { NAV_ICONS } from "@/components/layout/icons";

/**
 * The navigation list shared by the desktop sidebar and the mobile drawer. Presentational (it receives the pathname) so it renders
 * identically in both places. Links are real anchors: keyboard focus, Enter to follow, and aria-current="page" on the active section.
 */
export function NavList({ items, pathname, onNavigate, onGo, touch = false, cta }: {
  items: readonly NavItem[]; pathname: string | null | undefined; onNavigate?: () => void; onGo?: (href: string) => void; touch?: boolean;
  cta?: { href: string; label: string };
}) {
  const active = activeHref(items, pathname);
  return (
    <nav aria-label="Main" className="flex flex-1 flex-col gap-1 overflow-y-auto p-3">
      {cta && (
        <Link href={cta.href} onClick={onNavigate}
          className={cn("mb-2 flex items-center justify-center gap-2 rounded-full bg-primary px-4 text-sm font-semibold text-primary-foreground transition-opacity hover:opacity-90 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring", touch ? "py-3" : "py-2.5")}>
          <Plus className="h-4 w-4" aria-hidden="true" />{cta.label}
        </Link>
      )}
      {items.map(item => {
        const isActive = active === item.href;
        const Icon = NAV_ICONS[item.icon];
        return (
          <Link key={item.href} href={item.href} onClick={onNavigate} onNavigate={() => onGo?.(item.href)} aria-current={isActive ? "page" : undefined}
            className={cn("relative flex items-center gap-2.5 rounded-full px-3.5 text-sm font-semibold focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring",
              touch ? "py-2.5" : "py-2",
              isActive ? "bg-accent/10 text-primary before:absolute before:bottom-2 before:left-0 before:top-2 before:w-0.5 before:rounded-full before:bg-accent"
                       : "text-muted-foreground hover:bg-secondary hover:text-foreground")}>
            <Icon className="h-4 w-4" aria-hidden="true" />{item.label}
          </Link>
        );
      })}
    </nav>
  );
}

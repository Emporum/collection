import Link from "next/link";
import { cn } from "@/lib/utils";
import { activeHref, type NavItem } from "@/lib/nav";
import { NAV_ICONS } from "@/components/layout/icons";

/** Bottom tab bar for field salespeople on phones (/my/**). Large tap targets, safe-area aware, hidden from md up. */
export function MobileTabBar({ items, pathname, onGo }: { items: readonly NavItem[]; pathname: string | null | undefined; onGo?: (href: string) => void }) {
  const active = activeHref(items, pathname);
  if (items.length === 0) return null;
  return (
    <nav aria-label="Main" className="fixed inset-x-0 bottom-0 z-40 print:hidden border-t border-border bg-background/95 pb-[env(safe-area-inset-bottom)] md:hidden">
      <ul className="mx-auto flex max-w-md items-stretch justify-around gap-1 px-2 py-1.5">
        {items.map(item => {
          const isActive = active === item.href;
          const Icon = NAV_ICONS[item.icon];
          return (
            <li key={item.href} className="min-w-0 flex-1">
              <Link href={item.href} onNavigate={() => onGo?.(item.href)} aria-current={isActive ? "page" : undefined}
                className={cn("flex min-h-14 flex-col items-center justify-center gap-0.5 rounded-2xl px-1 text-[11px] font-semibold focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring",
                  isActive ? "bg-accent/10 text-primary" : "text-muted-foreground hover:bg-secondary hover:text-foreground")}>
                <Icon className={cn("h-5 w-5 transition-transform", isActive && "scale-110")} aria-hidden="true" />
                <span className="max-w-full truncate">{item.short ?? item.label}</span>
              </Link>
            </li>
          );
        })}
      </ul>
    </nav>
  );
}

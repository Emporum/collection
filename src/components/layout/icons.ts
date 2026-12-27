import { Archive, BadgeCheck, FileText, HandCoins, History, LayoutDashboard, ListChecks, UserRound, Wallet, BarChart3, ClipboardList, Route, type LucideIcon } from "lucide-react";
import type { IconName } from "@/lib/nav";

export const NAV_ICONS: Record<IconName, LucideIcon> = {
  dashboard: LayoutDashboard, bills: FileText, assignments: ClipboardList, collections: HandCoins,
  verification: BadgeCheck, handovers: ListChecks, salespeople: UserRound, reports: BarChart3, archive: Archive, history: History, wallet: Wallet, routes: Route,
};

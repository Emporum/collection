import { fromDb } from "./money.ts";

export type SheetBill = { bill_id: string; bill_number: string; bill_date: string; amount: string; collected: string; balance: string; pending: string;
  salesperson_id?: string | null; salesperson_name?: string | null; return_pending?: boolean; available?: string };
export type Sheet = { count: number; tooLarge: boolean; bills: SheetBill[]; totals: { amount: number; collected: number; balance: number; pending: number } };

// Returns null for anything that is not a complete sheet, so the page shows "-" rather than a zero that looks real.
export function parseSheet(data: unknown): Sheet | null {
  const d = data as Record<string, unknown> | null;
  if (!d || typeof d.bill_count !== "number" || !Array.isArray(d.bills) || typeof d.total_balance !== "string") return null;
  const tooLarge = d.too_large === true;
  if (!tooLarge && d.bills.length !== d.bill_count) return null;
  return { count: d.bill_count, tooLarge, bills: d.bills as SheetBill[], totals: { amount: fromDb(d.total_amount as string),
    collected: fromDb(d.total_collected as string), balance: fromDb(d.total_balance), pending: fromDb(d.total_pending as string) } };
}
export const PAGE_SIZE = 500;
export type Totals = Sheet["totals"] & { count: number };
export type SheetPage = { bills: SheetBill[]; hasMore: boolean; totals: Totals | null };
export type Cursor = { date: string; number: string; id: string };
export const cursorOf = (b: SheetBill): Cursor => ({ date: b.bill_date, number: b.bill_number, id: b.bill_id });
export const cursorArgs = (c: Cursor | null) => ({ p_after_date: c?.date ?? null, p_after_number: c?.number ?? null, p_after_id: c?.id ?? null });
export function parsePage(data: unknown): SheetPage | null {
  const d = data as Record<string, unknown> | null;
  if (!d || !Array.isArray(d.bills) || typeof d.has_more !== "boolean") return null;
  const t = d.totals as Record<string, unknown> | null;
  if (t && (typeof t.bill_count !== "number" || typeof t.total_balance !== "string")) return null;
  return { bills: d.bills as SheetBill[], hasMore: d.has_more, totals: t ? { count: t.bill_count as number, amount: fromDb(t.total_amount as string),
    collected: fromDb(t.total_collected as string), balance: fromDb(t.total_balance as string), pending: fromDb(t.total_pending as string) } : null };
}
// The whole sheet from ONE database call (one snapshot, migration 0016), then checked for completeness. null means the call
// failed or the response is not a complete sheet (for example cut short on the way), and nothing may be printed.
export async function loadCompleteSheet(fetchAll: () => Promise<SheetPage | null>): Promise<{ bills: SheetBill[]; totals: Totals } | null> {
  const page = await fetchAll();
  if (!page || page.hasMore || !page.totals) return null;
  const { bills, totals } = page;
  const sum = (k: "amount" | "collected" | "balance" | "pending") => bills.reduce((n, b) => n + fromDb(b[k]), 0);
  return bills.length === totals.count && new Set(bills.map(b => b.bill_id)).size === bills.length
    && (["amount", "collected", "balance", "pending"] as const).every(k => sum(k) === totals[k]) ? { bills, totals } : null;
}
export function ageDays(billDate: string, today: string): number {
  return Math.max(0, Math.round((Date.parse(`${today}T00:00:00Z`) - Date.parse(`${billDate}T00:00:00Z`)) / 86_400_000));
}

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
export function ageDays(billDate: string, today: string): number {
  return Math.max(0, Math.round((Date.parse(`${today}T00:00:00Z`) - Date.parse(`${billDate}T00:00:00Z`)) / 86_400_000));
}

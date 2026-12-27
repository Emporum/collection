import { addMonths } from "./dates.ts";
export type Row = { billNo: string; amount: number; collected: number; entry: number };

// Validates a multi-bill collection entry. Nothing is allocated silently: every amount is explicit.
export function summarizeCollection(rows: Row[]) {
  const errors: string[] = [];
  let assigned = 0, previously = 0, entered = 0;
  for (const r of rows) {
    const balance = r.amount - r.collected;
    if (r.entry < 0) errors.push(`${r.billNo}: amount cannot be negative`);
    if (r.entry > balance) errors.push(`${r.billNo}: ₹ entered exceeds the balance`);
    assigned += r.amount; previously += r.collected; entered += r.entry;
  }
  const totalCollected = previously + entered;
  return { assigned, previously, entered, totalCollected, outstanding: assigned - totalCollected, errors,
    perBill: rows.map(r => ({ billNo: r.billNo, balance: r.amount - r.collected - r.entry,
      status: r.amount - r.collected - r.entry === 0 ? "paid" : r.collected + r.entry > 0 ? "partial" : "unpaid" })) };
}
export function retentionUntil(paidDate: string, months = 24): string { return addMonths(paidDate, months); }
export function discrepancy(expected: number, received: number) { return Math.max(expected - received, 0); }
